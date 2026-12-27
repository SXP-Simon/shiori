import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/settings_subpages.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Resolver extends StreamResolver {
  final requests = <Completer<WatchSession>>[];
  @override
  Future<WatchSession> resolveWatch(
    String watchUrl, {
    AudioTrack lang = AudioTrack.sub,
    String animeSlug = '',
  }) {
    final request = Completer<WatchSession>();
    requests.add(request);
    return request.future;
  }
}

class _FailingStore extends LocalShelfStore {
  bool failNextSave = false;

  @override
  Future<void> saveDownloads(List<DownloadTaskRecord> records) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('Disk full');
    }
    await super.saveDownloads(records);
  }
}

class _PlaylistProbe extends Fake implements File {
  _PlaylistProbe(this.check);

  final Future<bool> Function() check;

  @override
  Future<bool> exists() => check();
}

class _DelayedSegment extends Fake implements Dio {
  _DelayedSegment(this.file);

  final File file;
  final started = Completer<String>();
  final finish = Completer<void>();

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async => Response<T>(
    requestOptions: RequestOptions(path: path),
    data: '#EXTM3U\n#EXTINF:2,\nsegment.ts\n#EXT-X-ENDLIST' as T,
  );

  @override
  Future<Response<dynamic>> download(
    String urlPath,
    dynamic savePath, {
    ProgressCallback? onReceiveProgress,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    bool deleteOnError = true,
    FileAccessMode fileAccessMode = FileAccessMode.write,
    String lengthHeader = Headers.contentLengthHeader,
    Object? data,
    Options? options,
  }) async {
    started.complete(savePath as String);
    await finish.future;
    // Emulate a write already scheduled when the task was cancelled.
    await file.create(recursive: true);
    await file.writeAsString('late segment');
    return Response(requestOptions: RequestOptions(path: urlPath));
  }
}

Future<Directory> _temporaryCache() async {
  final temp = await Directory.systemTemp.createTemp('shiori_offline_test_');
  addTearDown(() async {
    if (temp.parent.absolute.path == Directory.systemTemp.absolute.path &&
        temp.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .last
            .startsWith('shiori_offline_test_')) {
      await temp.delete(recursive: true);
    }
  });
  return Directory.fromUri(temp.uri.resolve('cache/')).create();
}

Future<File> _segment(
  Directory cache,
  int number, [
  AudioTrack audio = AudioTrack.sub,
]) async {
  final file = File.fromUri(
    cache.uri.resolve('fixture_ep${number}_${audio.name}/seg_00000.ts'),
  );
  await file.create(recursive: true);
  return file.writeAsString('partial');
}

Future<DownloadTaskRecord> _enqueue(
  HlsDownloadManager downloads,
  int number, [
  AudioTrack audio = AudioTrack.sub,
]) => downloads.enqueueEpisode(
  animeSlug: 'fixture',
  infoUrl: 'info',
  enTitle: 'test',
  jpTitle: '',
  posterUrl: '',
  episode: EpisodeItem(
    number: number,
    title: 'EP $number',
    watchUrl: 'new-$number',
  ),
  audio: audio,
);

DownloadTaskRecord _task(
  int number, {
  String dir = '',
  String playlist = '',
  AudioTrack audio = AudioTrack.sub,
}) => DownloadTaskRecord(
  id: DownloadTaskRecord.taskId('fixture', number, audio),
  animeSlug: 'fixture',
  infoUrl: 'info',
  enTitle: 'A very long series title for a download card',
  jpTitle: '',
  posterUrl: '',
  episodeNumber: number,
  episodeTitle: 'Episode $number',
  watchUrl: 'play-$number',
  audio: audio,
  status: playlist.isEmpty ? DownloadStatus.failed : DownloadStatus.completed,
  errorMessage: 'No source available',
  localDirPath: dir,
  localPlaylistPath: playlist,
  createdAtMs: number,
  updatedAtMs: number,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'Concurrent restores check playlists in bounded batches and publish once',
    () async {
      final store = LocalShelfStore();
      await store.init();
      await store.saveDownloads([
        for (var i = 1; i <= 19; i++) _task(i, playlist: 'playlist-$i'),
        _task(20).copyWith(status: DownloadStatus.completed),
        _task(21).copyWith(status: DownloadStatus.downloading),
        _task(22).copyWith(status: DownloadStatus.canceled),
        _task(23),
      ]);
      final downloads = HlsDownloadManager(store: store, resolver: _Resolver());
      final notifications = <int>[];
      downloads.addListener(() => notifications.add(downloads.allTasks.length));
      final release = Completer<void>();
      final checked = <String>[];
      await IOOverrides.runZoned(
        () async {
          final first = downloads.loadPersisted();
          final second = downloads.loadPersisted();
          await Future<void>.delayed(Duration.zero);
          expect(checked.length, inExclusiveRange(0, 19));
          expect(downloads.allTasks, isEmpty);
          expect(notifications, isEmpty);
          release.complete();
          await Future.wait([first, second]);
        },
        createFile: (path) => _PlaylistProbe(() async {
          checked.add(path);
          await release.future;
          if (path == 'playlist-19') throw FileSystemException('Unreadable');
          return path != 'playlist-1';
        }),
      );
      expect(
        checked,
        unorderedEquals([for (var i = 1; i <= 19; i++) 'playlist-$i']),
      );
      expect(notifications, [23]);
      expect(downloads.completedTasks, hasLength(17));
      DownloadTaskRecord task(int number) =>
          downloads.taskFor('fixture', number, AudioTrack.sub)!;
      for (final number in [1, 19, 20]) {
        expect(task(number).status, DownloadStatus.failed);
        expect(task(number).errorMessage, contains('播放列表已丢失'));
      }
      expect(task(21).status, DownloadStatus.failed);
      expect(task(21).errorMessage, contains('中断'));
      expect(task(22).status, DownloadStatus.canceled);
      expect(task(23).errorMessage, 'No source available');
    },
  );

  test(
    'A retry during restore keeps its files and survives a later reload',
    () async {
      final cache = await _temporaryCache();
      final partial = await _segment(cache, 1);
      final playlist = await File.fromUri(
        cache.uri.resolve('fixture_ep2_sub/index.m3u8'),
      ).create(recursive: true);
      final store = LocalShelfStore();
      await store.init();
      final missing = _task(
        1,
        dir: partial.parent.path,
        playlist: File.fromUri(partial.parent.uri.resolve('index.m3u8')).path,
      );
      await store.saveDownloads([
        missing,
        _task(2, dir: playlist.parent.path, playlist: playlist.path),
      ]);
      final resolver = _Resolver();
      final downloads = HlsDownloadManager(
        store: store,
        resolver: resolver,
        rootDirProvider: () async => cache,
      );
      await Future.wait([
        downloads.loadPersisted(),
        downloads.retryTask(missing.id),
      ]);
      expect(resolver.requests, hasLength(1));
      expect(downloads.activeTasks.single.localDirPath, partial.parent.path);
      expect(downloads.isEpisodeCached('fixture', 2, AudioTrack.sub), isTrue);
      await playlist.delete();
      expect(downloads.isEpisodeCached('fixture', 2, AudioTrack.sub), isFalse);
      await downloads.loadPersisted();
      expect(downloads.activeTasks.single.id, missing.id);
      expect(downloads.completedTasks, isEmpty);
      await downloads.clearAllDownloads();
      expect(await partial.exists(), isFalse);
      expect(store.loadDownloads(), isEmpty);
    },
  );

  test('iOS restores legacy cache paths after the app container moves', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final cache = await _temporaryCache();
    final segment = await _segment(cache, 1);
    final episode = segment.parent;
    const manifest =
        '#EXTM3U\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="key_0.bin"\n'
        '#EXT-X-MAP:URI="map_1.mp4"\n'
        '#EXTINF:2,\nseg_00000.ts\n#EXT-X-ENDLIST\n';
    final playlist = await File.fromUri(
      episode.uri.resolve('index.m3u8'),
    ).writeAsString(manifest);
    final subtitle = await File.fromUri(
      episode.uri.resolve('sub_0.vtt'),
    ).writeAsString('WEBVTT');
    for (final name in ['key_0.bin', 'map_1.mp4']) {
      await File.fromUri(episode.uri.resolve(name)).writeAsString(name);
    }
    final partial = await _segment(cache, 2);
    const oldRoot =
        '/var/mobile/Containers/Data/Application/old/Documents/shiori_downloads';
    const oldEpisode = '$oldRoot/fixture_ep1_sub';
    final other = await File.fromUri(
      cache.parent.uri.resolve('unrelated.m3u8'),
    ).writeAsString(manifest);
    await Link.fromUri(episode.uri.resolve('sub_1.vtt')).create(other.path);

    final store = LocalShelfStore();
    await store.init();
    await store.saveDownloads([
      _task(1, dir: oldEpisode, playlist: '$oldEpisode/index.m3u8').copyWith(
        subtitles: const [
          CachedSubtitle(
            label: 'English',
            lang: 'en',
            localPath: '$oldEpisode/sub_0.vtt',
          ),
          CachedSubtitle(
            label: 'Linked',
            lang: 'ja',
            localPath: '$oldEpisode/sub_1.vtt',
          ),
          CachedSubtitle(
            label: 'Other episode',
            lang: 'zh',
            localPath: '$oldRoot/fixture_ep2_sub/sub_0.vtt',
          ),
        ],
      ),
      _task(2, dir: '$oldRoot/fixture_ep2_sub'),
      _task(3, dir: other.parent.path, playlist: other.path),
    ]);
    final downloads = HlsDownloadManager(
      store: store,
      resolver: _Resolver(),
      rootDirProvider: () async => cache,
    );
    await downloads.loadPersisted();

    final recovered = downloads.completedTasks.single;
    expect(recovered.localDirPath, episode.path);
    expect(recovered.localPlaylistPath, playlist.path);
    expect(recovered.subtitles.single.localPath, subtitle.path);
    expect(recovered.subtitles.single.label, 'English');
    expect(await File(recovered.localPlaylistPath).readAsString(), manifest);
    expect(
      downloads.taskFor('fixture', 3, AudioTrack.sub)?.status,
      DownloadStatus.failed,
    );

    await downloads.deleteTask(_task(2).id);
    expect(await partial.exists(), isFalse);
    expect(await other.exists(), isTrue);
    final persisted = store.loadDownloads().singleWhere(
      (task) => task.id == recovered.id,
    );
    expect(persisted.localDirPath, 'fixture_ep1_sub');
    expect(persisted.localPlaylistPath, 'fixture_ep1_sub/index.m3u8');
    expect(persisted.subtitles.single.localPath, 'fixture_ep1_sub/sub_0.vtt');

    final moved = await cache.rename(
      Directory.fromUri(cache.parent.uri.resolve('moved/')).path,
    );
    final reinstalled = HlsDownloadManager(
      store: store,
      resolver: _Resolver(),
      rootDirProvider: () async => moved,
    );
    await reinstalled.loadPersisted();
    final movedTask = reinstalled.completedTasks.single;
    final movedPlaylist = File.fromUri(
      moved.uri.resolve(persisted.localPlaylistPath),
    );
    expect(movedTask.localPlaylistPath, movedPlaylist.path);
    expect(await movedPlaylist.readAsString(), manifest);
    for (final name in ['key_0.bin', 'map_1.mp4', 'seg_00000.ts']) {
      expect(
        await File.fromUri(movedPlaylist.uri.resolve(name)).exists(),
        isTrue,
      );
    }
    expect(
      await File(movedTask.subtitles.single.localPath).readAsString(),
      'WEBVTT',
    );
    await reinstalled.clearAllDownloads();
    expect(await movedPlaylist.exists(), isFalse);
    expect(await other.exists(), isTrue);
  });

  test(
    'Clearing cancels pending work without a late result restoring the queue',
    () async {
      final store = LocalShelfStore();
      await store.init();
      final resolver = _Resolver();
      final downloads = HlsDownloadManager(store: store, resolver: resolver);
      for (var i = 1; i <= 2; i++) {
        await _enqueue(downloads, i);
      }
      expect(downloads.activeTasks.length, 2);
      await downloads.clearAllDownloads();
      resolver.requests.single.completeError(StateError('Late failure'));
      await Future<void>.delayed(Duration.zero);
      expect(resolver.requests, hasLength(1));
      expect(downloads.allTasks, isEmpty);
      expect(store.loadDownloads(), isEmpty);
    },
  );

  test(
    'Deletion is confined to the corresponding episode in the local cache directory',
    () async {
      final cache = await _temporaryCache();
      final store = LocalShelfStore();
      await store.init();
      final owned = await Directory.fromUri(
        cache.uri.resolve('fixture_ep1_sub/'),
      ).create();
      final file = await File.fromUri(
        owned.uri.resolve('index.m3u8'),
      ).writeAsString('#EXTM3U');
      final other = await Directory.fromUri(
        cache.parent.uri.resolve('other/'),
      ).create();
      final retained = await File.fromUri(
        other.uri.resolve('index.m3u8'),
      ).writeAsString('#EXTM3U');
      final downloads = HlsDownloadManager(
        store: store,
        resolver: _Resolver(),
        rootDirProvider: () async => cache,
      );
      await store.saveDownloads([
        _task(1, dir: owned.path, playlist: file.path),
        _task(2, dir: other.path, playlist: retained.path),
      ]);
      await downloads.loadPersisted();
      expect(
        downloads
            .completedTaskFor(
              slug: 'fixture',
              episodeNumber: 0,
              audio: AudioTrack.sub,
              watchUrl: 'play-2',
            )
            ?.episodeNumber,
        2,
      );
      expect(
        downloads.completedTaskFor(
          slug: 'fixture',
          episodeNumber: 0,
          audio: AudioTrack.sub,
          watchUrl: 'play-3',
        ),
        isNull,
      );
      await downloads.clearAllDownloads();
      expect(await file.exists(), isFalse);
      expect(await retained.exists(), isTrue);
    },
  );

  test(
    'Failed re-selection and retries retain partial files for deletion',
    () async {
      final cache = await _temporaryCache();
      final segment = await _segment(cache, 1);
      final dub = await _segment(cache, 1, AudioTrack.dub);
      final next = await _segment(cache, 2);
      final store = LocalShelfStore();
      await store.init();
      final old = _task(1, dir: segment.parent.path).copyWith(
        status: DownloadStatus.canceled,
        downloadedSegments: 1,
        totalSegments: 3,
        progress: 1 / 3,
        bytesDownloaded: 7,
      );
      await store.saveDownloads([
        old,
        _task(1, dir: dub.parent.path, audio: AudioTrack.dub),
        _task(2, dir: next.parent.path),
      ]);
      final resolver = _Resolver();
      final downloads = HlsDownloadManager(
        store: store,
        resolver: resolver,
        rootDirProvider: () async => cache,
      );
      await downloads.loadPersisted();
      final queued = await _enqueue(downloads, 1);
      expect(queued.localDirPath, old.localDirPath);
      expect(queued.watchUrl, 'new-1');
      expect(queued.progress, 0);
      expect(queued.bytesDownloaded, 0);
      expect(queued.downloadedSegments, 0);
      expect(queued.errorMessage, isEmpty);
      await downloads.cancelTask(queued.id);
      await downloads.retryTask(queued.id);
      expect(resolver.requests, hasLength(2));
      resolver.requests.first.completeError(StateError('Late result'));
      resolver.requests.last.completeError(StateError('Offline'));
      await Future<void>.delayed(Duration.zero);
      final failed = store.loadDownloads().singleWhere((t) => t.id == old.id);
      expect(failed.status, DownloadStatus.failed);
      expect(failed.errorMessage, 'Offline');
      expect(failed.localDirPath, old.localDirPath);
      await downloads.loadPersisted();
      await downloads.deleteTask(old.id);
      expect(segment.parent.existsSync(), isFalse);
      expect(next.existsSync(), isTrue);
      expect(dub.existsSync(), isTrue);
      expect(store.loadDownloads(), hasLength(2));
    },
  );

  test(
    'A stale path cannot remove a different episode or audio track',
    () async {
      final cache = await _temporaryCache();
      final dub = await _segment(cache, 1, AudioTrack.dub);
      final next = await _segment(cache, 2);
      final store = LocalShelfStore();
      await store.init();
      await store.saveDownloads([
        _task(1, dir: dub.parent.path),
        _task(3, dir: next.parent.path),
      ]);
      final downloads = HlsDownloadManager(
        store: store,
        resolver: _Resolver(),
        rootDirProvider: () async => cache,
      );
      await downloads.loadPersisted();
      await _enqueue(downloads, 1);
      await _enqueue(downloads, 3);
      await downloads.clearAllDownloads();
      expect(next.existsSync(), isTrue);
      expect(dub.existsSync(), isTrue);
      expect(store.loadDownloads(), isEmpty);
    },
  );

  test('A queue save failure leaves the previous attempt retryable', () async {
    final cache = await _temporaryCache();
    final segment = await _segment(cache, 1);
    final store = _FailingStore();
    await store.init();
    final previous = _task(1, dir: segment.parent.path);
    await store.saveDownloads([previous]);
    final resolver = _Resolver();
    final downloads = HlsDownloadManager(
      store: store,
      resolver: resolver,
      rootDirProvider: () async => cache,
    );
    await downloads.loadPersisted();
    store.failNextSave = true;
    await expectLater(_enqueue(downloads, 1), throwsStateError);
    expect(downloads.allTasks.single.status, DownloadStatus.failed);
    expect(downloads.allTasks.single.localDirPath, previous.localDirPath);
    expect(resolver.requests, isEmpty);
    await downloads.retryTask(previous.id);
    expect(resolver.requests, hasLength(1));
    await downloads.clearAllDownloads();
    expect(segment.parent.existsSync(), isFalse);
    expect(store.loadDownloads(), isEmpty);
  });

  test('Cleanup never follows a linked episode or linked cache root', () async {
    final cache = await _temporaryCache();
    final outside = await Directory.fromUri(
      cache.parent.uri.resolve('outside/'),
    ).create();
    final retained = await _segment(outside, 1);
    final linkedEpisode = await Link.fromUri(
      cache.uri.resolve('fixture_ep1_sub'),
    ).create(retained.parent.path);
    final store = LocalShelfStore();
    await store.init();
    final downloads = HlsDownloadManager(
      store: store,
      resolver: _Resolver(),
      rootDirProvider: () async => cache,
    );
    await store.saveDownloads([_task(1, dir: linkedEpisode.path)]);
    await downloads.loadPersisted();
    await downloads.clearAllDownloads();
    expect(retained.existsSync(), isTrue);
    expect(linkedEpisode.existsSync(), isTrue);

    final root = await Link.fromUri(
      cache.parent.uri.resolve('linked_root'),
    ).create(outside.path);
    final linkedCache = Directory(root.path);
    final task = _task(
      1,
      dir: Directory.fromUri(linkedCache.uri.resolve('fixture_ep1_sub')).path,
    );
    await store.saveDownloads([task]);
    final moved = HlsDownloadManager(
      store: store,
      resolver: _Resolver(),
      rootDirProvider: () async => linkedCache,
    );
    await moved.loadPersisted();
    await expectLater(
      moved.clearAllDownloads(),
      throwsA(isA<FileSystemException>()),
    );
    expect(retained.existsSync(), isTrue);
    expect(store.loadDownloads().single.id, task.id);
  });

  test(
    'Clearing a missing playlist still removes its managed segments',
    () async {
      final cache = await _temporaryCache();
      final segment = await _segment(cache, 1);
      final store = LocalShelfStore();
      await store.init();
      await store.saveDownloads([
        _task(
          1,
          dir: segment.parent.path,
          playlist: File.fromUri(segment.parent.uri.resolve('index.m3u8')).path,
        ),
      ]);
      final downloads = HlsDownloadManager(
        store: store,
        resolver: _Resolver(),
        rootDirProvider: () async => cache,
      );
      await downloads.loadPersisted();
      expect(downloads.allTasks.single.status, DownloadStatus.failed);
      await downloads.clearAllDownloads();
      expect(segment.parent.existsSync(), isFalse);
      expect(store.loadDownloads(), isEmpty);
    },
  );

  test(
    'Deletion drains late segment writes before a new attempt starts',
    () async {
      final cache = await _temporaryCache();
      final segment = File.fromUri(
        cache.uri.resolve('fixture_ep1_sub/seg_00000.ts'),
      );
      final dio = _DelayedSegment(segment);
      final store = LocalShelfStore();
      await store.init();
      final resolver = _Resolver();
      final downloads = HlsDownloadManager(
        store: store,
        resolver: resolver,
        dio: dio,
        rootDirProvider: () async => cache,
      );
      final task = await _enqueue(downloads, 1);
      resolver.requests.single.complete(
        const WatchSession(
          animeSlug: 'fixture',
          watchUrl: 'new-1',
          enTitle: 'test',
          jpTitle: '',
          episodeNumber: 1,
          episodeTitle: 'EP 1',
          lang: AudioTrack.sub,
          nativeSources: [
            HlsStreamSource(
              id: 'local',
              name: 'local',
              m3u8Url: 'https://example.invalid/media.m3u8',
            ),
          ],
        ),
      );
      expect(await dio.started.future, segment.path);
      final deletion = downloads.deleteTask(task.id);
      final newAttempt = _enqueue(downloads, 1);
      await Future<void>.delayed(Duration.zero);
      expect(downloads.allTasks.single.status, DownloadStatus.canceled);
      dio.finish.complete();
      await deletion;
      await newAttempt;
      expect(segment.parent.existsSync(), isFalse);
      expect(resolver.requests, hasLength(2));
      expect(downloads.allTasks.single.status, DownloadStatus.resolving);
      await downloads.clearAllDownloads();
      expect(store.loadDownloads(), isEmpty);
    },
  );

  group('Download picker', () {
    late Directory cache;
    late LocalShelfStore store;
    late _Resolver resolver;
    late HlsDownloadManager downloads;
    late AppController controller;

    setUp(() async {
      cache = await _temporaryCache();
      store = LocalShelfStore();
      await store.init();
      // Block the first resolution, keeping the real queue and storage
      // observable without contacting a source or downloading media.
      resolver = _Resolver();
      downloads = HlsDownloadManager(
        store: store,
        resolver: resolver,
        rootDirProvider: () async => cache,
      );
      controller = AppController(
        store: store,
        resolver: resolver,
        downloads: downloads,
      );
      addTearDown(downloads.dispose);
      addTearDown(controller.dispose);
    });

    Finder tile(int n) => find.byKey(ValueKey('download-episode-$n'));
    bool selected(WidgetTester tester, int n) =>
        tester.widget<PrismPress>(tile(n)).selected == true;

    Future<void> open(
      WidgetTester tester, {
      int? current,
      AudioTrack? audio,
      List<int>? numbers,
      Size size = const Size(390, 844),
      double scale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Gaps in this reverse-ordered catalogue put the 24-item page
      // boundaries at 1–29, 31–59 and 61–72.
      final order =
          numbers ??
          [
            for (var i = 72; i >= 1; i--)
              if (i % 5 != 0) i,
          ];
      final detail = AnimeDetail(
        slug: 'fixture',
        infoUrl: 'info',
        enTitle: 'A long series to download on a small screen',
        jpTitle: '',
        posterUrl: '',
        episodes: [
          for (final n in order)
            EpisodeItem(
              number: n,
              title: 'Episode $n',
              watchUrl: 'play-$n',
              hasDub: n != 69,
            ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.defaultPalette,
            Brightness.dark,
          ),
          locale: AppLanguage.en.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(),
        ),
      );
      unawaited(
        showEpisodeDownloadSheet(
          tester.element(find.byType(Scaffold)),
          controller: controller,
          detail: detail,
          currentEpisode: current == null
              ? null
              : EpisodeItem(
                  number: current,
                  title: 'Now playing',
                  watchUrl: 'current-$current',
                  hasDub: true,
                ),
          currentAudio: audio,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Only current uses the player URL and audio without changing preferences',
      (tester) async {
        await open(tester, current: 68, audio: AudioTrack.dub);
        for (final range in ['1–29', '31–59', '61–72']) {
          expect(find.text(range), findsOneWidget);
        }
        expect(tile(59), findsNothing);
        expect(tile(70), findsNothing);
        expect(selected(tester, 68), isTrue);
        expect(tester.widget<PrismPress>(tile(69)).onTap, isNull);
        await _tap(tester, tile(71));
        expect(find.text('Download 2 episodes'), findsOneWidget);
        await _tap(tester, find.text('Only ep. 68'));
        expect(selected(tester, 68), isTrue);
        expect(selected(tester, 71), isFalse);
        await _tap(tester, find.text('Download 1 episode'));
        final saved = store.loadDownloads().single;
        expect(saved.id, 'fixture|68|dub');
        expect(saved.watchUrl, 'current-68');
        expect(controller.preferredAudio, AudioTrack.sub);
        expect(resolver.requests, hasLength(1));
      },
    );

    testWidgets(
      'From current skips missing, unavailable, saved, paused and active tracks',
      (tester) async {
        const dub = AudioTrack.dub;
        await tester.runAsync(() async {
          final playlist = await File.fromUri(
            cache.uri.resolve('fixture_ep59_dub/index.m3u8'),
          ).create(recursive: true);
          await store.saveDownloads([
            _task(
              59,
              audio: dub,
              dir: playlist.parent.path,
              playlist: playlist.path,
            ),
            _task(61, audio: dub).copyWith(
              status: DownloadStatus.paused,
              progress: .5,
              downloadedSegments: 2,
              totalSegments: 4,
            ),
          ]);
          await downloads.loadPersisted();
          await _enqueue(downloads, 62, dub);
          await _enqueue(downloads, 63, dub);
        });
        await open(tester, current: 58, audio: dub);
        expect(find.textContaining('1 saved'), findsOneWidget);
        await _tap(tester, find.text('From ep. 58'));
        expect(selected(tester, 58), isTrue);
        expect(selected(tester, 59), isFalse);
        await _tap(tester, find.text('61–72'));
        for (final n in [61, 62, 63, 69]) {
          expect(selected(tester, n), isFalse);
        }
        for (final n in [64, 66, 67, 68, 71, 72]) {
          expect(selected(tester, n), isTrue);
        }
        await _tap(tester, find.text('Download 7 episodes'));
        final saved = {
          for (final item in store.loadDownloads()) item.episodeNumber: item,
        };
        expect(
          saved.keys,
          unorderedEquals([58, 59, 61, 62, 63, 64, 66, 67, 68, 71, 72]),
        );
        expect(saved.values.map((task) => task.audio), everyElement(dub));
        expect(saved[59]!.isCompleted, isTrue);
        expect(saved[61]!.isPaused, isTrue);
        expect(saved[61]!.progress, .5);
        expect(saved[62]!.watchUrl, 'new-62');
        expect(saved[63]!.watchUrl, 'new-63');
        expect(resolver.requests, hasLength(1));
      },
    );

    testWidgets(
      'Selection spans ranges but switching audio clears earlier choices',
      (tester) async {
        await open(tester);
        await _tap(tester, tile(1));
        await _tap(tester, find.text('31–59'));
        await _tap(tester, tile(39));
        await _tap(tester, find.text('61–72'));
        await _tap(tester, tile(69));
        expect(find.text('Download 3 episodes'), findsOneWidget);
        await _tap(tester, find.text('DUB'));
        expect(find.text('Select episodes'), findsOneWidget);
        expect(selected(tester, 69), isFalse);
        await _tap(tester, tile(68));
        await _tap(tester, find.text('1–29'));
        expect(selected(tester, 1), isFalse);
        await _tap(tester, tile(3));
        await _tap(tester, find.text('31–59'));
        expect(selected(tester, 39), isFalse);
        await _tap(tester, tile(58));
        await _tap(tester, find.text('61–72'));
        expect(selected(tester, 68), isTrue);
        await _tap(tester, find.text('Download 3 episodes'));
        expect(
          store.loadDownloads().map((task) => task.id),
          unorderedEquals([
            'fixture|3|dub',
            'fixture|58|dub',
            'fixture|68|dub',
          ]),
        );
      },
    );

    testWidgets(
      'An episode queued while selecting drops out without losing other choices',
      (tester) async {
        await _enqueue(downloads, 1);
        await open(tester, current: 68, audio: AudioTrack.dub);
        await _tap(tester, tile(72));
        expect(find.text('Download 2 episodes'), findsOneWidget);
        await _enqueue(downloads, 68, AudioTrack.dub);
        await tester.pumpAndSettle();
        expect(selected(tester, 68), isFalse);
        expect(selected(tester, 72), isTrue);
        await _tap(tester, find.text('Download 1 episode'));
        expect(
          store.loadDownloads().map((task) => task.watchUrl),
          unorderedEquals(['new-1', 'new-68', 'play-72']),
        );
      },
    );

    testWidgets(
      'Tapping a queued episode at the bottom reveals pause, resume and cancel',
      (tester) async {
        await _enqueue(downloads, 1);
        final queued = await _enqueue(downloads, 58);
        await open(tester, current: 57, size: const Size(320, 568), scale: 1.5);
        final body = find
            .descendant(
              of: find.byType(NouveauGlassBottomSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        final scroll = tester.state<ScrollableState>(body).position;
        final footer = find.text('Download 1 episode');
        final origin = tester.getCenter(footer);
        expect(scroll.maxScrollExtent, greaterThan(0));
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(tester.getCenter(footer), origin);
        expect(tile(58).hitTestable(), findsOneWidget);
        await tester.tap(tile(58));
        await tester.pumpAndSettle();
        // Using ensureVisible here would hide an off-screen task panel.
        final pause = find.text('Pause download');
        expect(pause.hitTestable(), findsOneWidget);
        await tester.tap(pause);
        await tester.pumpAndSettle();
        DownloadStatus storedStatus() => store
            .loadDownloads()
            .singleWhere((task) => task.id == queued.id)
            .status;
        expect(storedStatus(), DownloadStatus.paused);
        await _tap(tester, find.text('Resume download'));
        expect(storedStatus(), DownloadStatus.queued);
        await _tap(tester, find.text('Cancel download'));
        expect(find.text('Cancel download?'), findsOneWidget);
        await _tap(tester, find.text('Keep task'));
        expect(storedStatus(), DownloadStatus.queued);
        await _tap(tester, find.text('Cancel download'));
        await _tap(tester, find.widgetWithText(TextButton, 'Cancel download'));
        expect(storedStatus(), DownloadStatus.canceled);
        expect(
          downloads.taskFor('fixture', 1, AudioTrack.sub)!.isActive,
          isTrue,
        );
        expect(find.text('Retry download'), findsOneWidget);
        await _tap(tester, find.text('Retry download'));
        expect(storedStatus(), DownloadStatus.queued);
      },
    );

    testWidgets(
      'Only the distinct range choices appear when one episode remains',
      (tester) async {
        await store.saveDownloads([
          _task(11).copyWith(status: DownloadStatus.paused),
        ]);
        await downloads.loadPersisted();
        await open(tester, current: 11, numbers: [11, 12]);
        expect(find.text('From ep. 11'), findsNothing);
        expect(find.text('Only ep. 11'), findsNothing);
        await _tap(tester, find.text('Select all available'));
        expect(selected(tester, 11), isFalse);
        expect(selected(tester, 12), isTrue);
        await _tap(tester, find.text('Download 1 episode'));
        expect(
          downloads.taskFor('fixture', 11, AudioTrack.sub)!.isPaused,
          isTrue,
        );
        expect(
          downloads.taskFor('fixture', 12, AudioTrack.sub)!.isActive,
          isTrue,
        );
      },
    );

    testWidgets('Short landscape windows can still reach the download action', (
      tester,
    ) async {
      await open(
        tester,
        current: 6,
        numbers: List.generate(12, (i) => i + 1),
        size: const Size(468, 184),
      );
      final button = find.text('Download 1 episode');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(store.loadDownloads().single.episodeNumber, 6);
      expect(find.byType(NouveauGlassBottomSheet), findsNothing);
    });
  });

  for (final language in AppLanguage.values) {
    final tr = language.tr;
    testWidgets(
      'Batch selection requeues partial episodes only on the selected track (${language.name})',
      (tester) async {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final store = LocalShelfStore();
        final resolver = _Resolver();
        late Directory cache;
        late File partial;
        late File failed;
        final downloads = HlsDownloadManager(
          store: store,
          resolver: resolver,
          rootDirProvider: () async => cache,
        );
        final controller = AppController(
          store: store,
          resolver: resolver,
          downloads: downloads,
        );
        addTearDown(controller.dispose);
        await tester.runAsync(() async {
          cache = await _temporaryCache();
          partial = await _segment(cache, 1);
          failed = await _segment(cache, 2);
          final playlist = await File.fromUri(
            cache.uri.resolve('fixture_ep3_sub/index.m3u8'),
          ).create(recursive: true);
          await store.init();
          await store.saveDownloads([
            _task(
              1,
              dir: partial.parent.path,
            ).copyWith(status: DownloadStatus.canceled),
            _task(2, dir: failed.parent.path),
            _task(3, dir: playlist.parent.path, playlist: playlist.path),
          ]);
          await downloads.loadPersisted();
          await _enqueue(downloads, 5);
          await _enqueue(downloads, 1, AudioTrack.dub);
        });
        const detail = AnimeDetail(
          slug: 'fixture',
          infoUrl: 'info',
          enTitle: 'test',
          jpTitle: '',
          posterUrl: '',
          episodes: [
            EpisodeItem(
              number: 1,
              title: '1',
              watchUrl: 'fresh-1',
              hasDub: true,
            ),
            EpisodeItem(number: 2, title: '2', watchUrl: 'fresh-2'),
            EpisodeItem(number: 3, title: '3', watchUrl: 'fresh-3'),
            EpisodeItem(
              number: 4,
              title: '4',
              watchUrl: 'fresh-4',
              hasSub: false,
              hasDub: true,
            ),
            EpisodeItem(number: 5, title: '5', watchUrl: 'fresh-5'),
          ],
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: language.locale,
            localizationsDelegates: AppLanguage.localizationsDelegates,
            supportedLocales: AppLanguage.supportedLocales,
            theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showEpisodeDownloadSheet(
                    context,
                    controller: controller,
                    detail: detail,
                  ),
                  child: const Text('选集'),
                ),
              ),
            ),
          ),
        );
        await _tap(tester, find.text('选集'));
        await _tap(tester, find.text(tr('全选未缓存', 'Select all available')));
        expect(
          find.text(tr('开始缓存（2 集）', 'Download 2 episodes')),
          findsOneWidget,
        );
        await _tap(tester, find.text('DUB'));
        expect(find.text(tr('请选择集数', 'Select episodes')), findsOneWidget);
        await _tap(tester, find.text(tr('全选未缓存', 'Select all available')));
        expect(
          find.text(tr('开始缓存（1 集）', 'Download 1 episode')),
          findsOneWidget,
        );
        await _tap(tester, find.text('SUB'));
        await _tap(tester, find.text(tr('全选未缓存', 'Select all available')));
        await _tap(tester, find.text(tr('开始缓存（2 集）', 'Download 2 episodes')));
        for (final number in [1, 2]) {
          final queued = downloads.taskFor('fixture', number, AudioTrack.sub)!;
          expect(queued.status, DownloadStatus.queued);
          expect(queued.watchUrl, 'fresh-$number');
          expect(
            queued.localDirPath,
            (number == 1 ? partial : failed).parent.path,
          );
        }
        expect(
          downloads.taskFor('fixture', 1, AudioTrack.dub)?.watchUrl,
          'new-1',
        );
        expect(downloads.taskFor('fixture', 4, AudioTrack.sub), isNull);
        expect(downloads.isEpisodeCached('fixture', 3, AudioTrack.sub), isTrue);
        await tester.runAsync(downloads.clearAllDownloads);
        expect(partial.existsSync(), isFalse);
        expect(failed.existsSync(), isFalse);
        expect(store.loadDownloads(), isEmpty);
        expect(resolver.requests, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    for (final settings in [true, false]) {
      testWidgets(
        'Offline deletion requires confirmation and respects cancel in ${settings ? 'settings' : 'the shelf'} (${language.name})',
        (tester) async {
          tester.view.physicalSize = const Size(310, 760);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final controller = AppController();
          await tester.runAsync(() async {
            await controller.bootstrap(fetchRemote: false);
            await controller.store.saveDownloads([_task(1), _task(2)]);
            await controller.downloads.loadPersisted();
          });
          await tester.pumpWidget(
            MaterialApp(
              locale: language.locale,
              localizationsDelegates: AppLanguage.localizationsDelegates,
              supportedLocales: AppLanguage.supportedLocales,
              theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.dark),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(1.5)),
                child: child!,
              ),
              home: settings
                  ? PlaybackStorageSettingsScreen(controller: controller)
                  : Scaffold(
                      body: ShelfScreen(
                        controller: controller,
                        paneNotifier: ValueNotifier(2),
                      ),
                    ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (!settings) {
            await _tap(
              tester,
              find.byTooltip(tr('删除缓存', 'Remove download')).first,
            );
            expect(
              find.text(tr('删除本集缓存？', 'Remove download?')),
              findsOneWidget,
            );
            await _tap(tester, find.text(tr('保留缓存', 'Keep downloads')));
          }
          final button = find.text(
            settings
                ? tr('清空', 'Clear all')
                : tr('清空全部离线缓存', 'Remove all downloads'),
          );
          await _tap(tester, button);
          expect(
            find.text(tr('清空全部离线缓存？', 'Remove all downloads?')),
            findsOneWidget,
          );
          await _tap(tester, find.text(tr('保留缓存', 'Keep downloads')));
          expect(controller.downloads.allTasks.length, 2);
          await _tap(tester, button);
          await _tap(tester, find.text(tr('确认清空', 'Remove all')));
          expect(controller.downloads.allTasks, isEmpty);
          expect(controller.store.loadDownloads(), isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
