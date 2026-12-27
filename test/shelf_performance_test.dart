import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/services/updates/update_model.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

DownloadTaskRecord _task(
  int index, [
  DownloadStatus status = DownloadStatus.completed,
  String slug = 'show',
]) => DownloadTaskRecord(
  id: DownloadTaskRecord.taskId(slug, index, AudioTrack.sub),
  animeSlug: slug,
  infoUrl: '',
  enTitle: 'Series $slug',
  jpTitle: '',
  posterUrl: '',
  episodeNumber: index,
  episodeTitle: '',
  watchUrl: '',
  audio: AudioTrack.sub,
  status: status,
  progress: .25,
  downloadedSegments: 1,
  totalSegments: 4,
  localPlaylistPath: status == DownloadStatus.completed ? 'local.m3u8' : '',
  createdAtMs: index,
  updatedAtMs: index,
);

class _Downloads extends HlsDownloadManager {
  _Downloads() : super(resolver: StreamResolver(), store: LocalShelfStore());

  var _items = <DownloadTaskRecord>[];
  int listReads = 0;
  int countReads = 0;

  @override
  final ValueNotifier<int> libraryChanges = ValueNotifier(0);

  void publish(List<DownloadTaskRecord> items, {bool progressOnly = false}) {
    _items = items;
    if (!progressOnly) libraryChanges.value++;
    notifyListeners();
  }

  @override
  void dispose() {
    libraryChanges.dispose();
    super.dispose();
  }

  @override
  List<DownloadTaskRecord> get allTasks {
    listReads++;
    return _items;
  }

  @override
  DownloadTaskRecord? taskFor(
    String slug,
    int episodeNumber,
    AudioTrack audio, {
    String? watchUrl,
  }) => _items
      .where(
        (task) =>
            task.animeSlug == slug &&
            task.episodeNumber == episodeNumber &&
            task.audio == audio,
      )
      .firstOrNull;

  @override
  int get activeCount {
    countReads++;
    return _items.where((task) => task.isActive).length;
  }

  @override
  int get completedCount => _items.where((task) => task.isCompleted).length;

  @override
  Future<void> cancelTask(String id) async {
    expect(id, _items.single.id);
    publish([_items.single.copyWith(status: DownloadStatus.canceled)]);
  }

  @override
  Future<void> retryTask(String id) async {
    expect(id, _items.single.id);
    publish([_items.single.copyWith(status: DownloadStatus.downloading)]);
  }
}

class _Updates extends UpdateController {
  void announce() {
    release = const AppRelease(
      version: '2.0.0',
      tagName: 'v2.0.0',
      title: 'Shiori',
      notes: '',
      assets: [],
    );
    phase = UpdatePhase.available;
    notifyListeners();
  }
}

class _Controller extends AppController {
  _Controller({required super.downloads, required super.updates});

  int savedReads = 0;
  int historyReads = 0;

  // Module-only changes must reach the shelf without a global rebuild.
  @override
  void notifyListeners() {}

  @override
  List<AnimeCardItem> get bookmarks {
    savedReads++;
    return super.bookmarks;
  }

  @override
  List<WatchProgress> get resumeList {
    historyReads++;
    return super.resumeList;
  }
}

void main() {
  late _Downloads downloads;
  late _Updates updates;
  late _Controller controller;
  late ValueNotifier<int> pane;

  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    downloads = _Downloads();
    updates = _Updates();
    controller = _Controller(downloads: downloads, updates: updates);
    pane = ValueNotifier(0);
  });

  tearDown(() {
    pane.dispose();
    controller.dispose();
    downloads.dispose();
  });

  Future<void> mount(WidgetTester tester, {bool settings = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
        home: Scaffold(
          body: ShelfScreen(
            controller: controller,
            paneNotifier: pane,
            settingsOnly: settings,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'A history shortcut visits only history; offline rows are lazy and retain scroll',
    (tester) async {
      downloads.publish(List.generate(1000, (i) => _task(i + 1)));
      pane.value = 1;
      await mount(tester);
      expect(controller.historyReads, greaterThan(0));
      expect(controller.savedReads, 0);
      expect(downloads.listReads, 0);

      await tester.tap(find.text('Offline'));
      await tester.pumpAndSettle();
      expect(pane.value, 2);
      expect(find.text('Episode 1'), findsOneWidget);
      expect(find.text('Episode 1000', skipOffstage: false), findsNothing);
      final rows = find.byTooltip('Remove download', skipOffstage: false);
      expect(rows.evaluate().length, inInclusiveRange(1, 24));

      final scrollable = find.descendant(
        of: find.byKey(const PageStorageKey('shelf.offline')),
        matching: find.byType(Scrollable),
      );
      ScrollPosition position() =>
          tester.state<ScrollableState>(scrollable).position;
      position().jumpTo(2200);
      await tester.pumpAndSettle();
      expect(find.text('Episode 1', skipOffstage: false), findsNothing);
      expect(rows.evaluate().length, inInclusiveRange(1, 24));

      pane.value = 0;
      await tester.pumpAndSettle();
      expect(controller.savedReads, greaterThan(0));
      final previous = downloads.listReads;
      downloads.publish(List.generate(1001, (i) => _task(i + 1)));
      await tester.pump();
      expect(downloads.listReads, previous);
      pane.value = 2;
      await tester.pumpAndSettle();
      expect(position().pixels, closeTo(2200, .01));
      expect(downloads.listReads, greaterThan(previous));
    },
  );

  testWidgets(
    'Offline controls respond to task changes without global notifications',
    (tester) async {
      pane.value = 2;
      await mount(tester);
      expect(find.text('No downloads yet'), findsOneWidget);
      downloads.publish([_task(4, DownloadStatus.downloading)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('25% (1/4)'), findsOneWidget);
      final snapshots = downloads.listReads;
      downloads.publish([
        _task(
          4,
          DownloadStatus.downloading,
        ).copyWith(progress: .75, downloadedSegments: 3),
      ], progressOnly: true);
      await tester.pumpAndSettle();
      expect(find.textContaining('75% (3/4)'), findsOneWidget);
      expect(downloads.listReads, snapshots);
      await tester.tap(find.byTooltip('Cancel download'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel download?'), findsOneWidget);
      await tester.tap(find.text('Keep task'));
      await tester.pumpAndSettle();
      expect(find.textContaining('75% (3/4)'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel download'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel download'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Canceled'), findsOneWidget);
      await tester.tap(find.byTooltip('Retry download'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Cancel download'), findsOneWidget);
      downloads.publish([_task(4)]);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Play offline'), findsOneWidget);
      expect(find.byTooltip('Remove download'), findsOneWidget);
      expect(find.text('Remove all downloads'), findsOneWidget);
      downloads.publish([]);
      await tester.pumpAndSettle();
      expect(find.text('No downloads yet'), findsOneWidget);
      expect(controller.historyReads, 0);
      expect(controller.savedReads, 0);
    },
  );

  testWidgets(
    'Only visible shows build, and a segment leaves the list intact',
    (tester) async {
      pane.value = 2;
      final library = [
        _task(1, DownloadStatus.downloading, 'active'),
        for (var i = 2; i <= 1000; i++)
          _task(i, DownloadStatus.completed, '$i'),
      ];
      downloads.publish(library);
      await mount(tester);
      final cards = find.byType(NouveauNetworkImage, skipOffstage: false);
      expect(cards.evaluate().length, inInclusiveRange(1, 16));
      expect(find.text('Series 1000', skipOffstage: false), findsNothing);
      final poster = tester.widget(cards.first);
      final snapshots = downloads.listReads;
      downloads.publish([
        library.first.copyWith(progress: .5, bytesDownloaded: 1 << 22),
        ...library.skip(1),
      ], progressOnly: true);
      await tester.pump();
      expect(find.text('0 downloaded · 4.0 MB'), findsOneWidget);
      expect(find.text('1000 shows · 999 downloaded · 4.0 MB'), findsOneWidget);
      expect(tester.widget(cards.first), same(poster));
      expect(downloads.listReads, snapshots);
    },
  );

  testWidgets(
    'Settings counts and update badges observe only their own modules',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await mount(tester, settings: true);
      expect(find.textContaining('downloading'), findsNothing);
      downloads.publish([_task(2, DownloadStatus.downloading)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 downloading'), findsOneWidget);
      final reads = downloads.countReads;
      downloads.publish([
        _task(2, DownloadStatus.downloading).copyWith(progress: .5),
      ], progressOnly: true);
      await tester.pump();
      expect(downloads.countReads, reads);
      downloads.publish([_task(2), _task(3)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 downloaded'), findsOneWidget);
      updates.announce();
      await tester.pumpAndSettle();
      expect(find.text('v2.0.0 is available'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
      expect(downloads.listReads, 0);
    },
  );
}
