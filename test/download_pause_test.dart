import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/downloads/subscription_download.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/watch_network.dart';

class _Store extends LocalShelfStore {
  String saved = '[]';
  Completer<void>? saving;
  int writes = 0;
  bool failNext = false;

  @override
  Future<void> saveDownloads(List<DownloadTaskRecord> records) async {
    writes++;
    if (failNext) {
      failNext = false;
      throw const FileSystemException('Cannot save');
    }
    final data = DownloadTaskRecord.encodeList(records);
    final blocked = saving;
    saving = null;
    if (blocked != null) await blocked.future;
    saved = data;
  }

  @override
  List<DownloadTaskRecord> loadDownloads() => [
    for (final row in jsonDecode(saved) as List)
      DownloadTaskRecord.fromJson(row as Map<String, dynamic>),
  ];
}

class _Resolver extends StreamResolver {
  final requests = <int>[];
  final gates = <int, Completer<void>>{};
  String line = 'main', signature = 'original', header = 'test';
  HlsStreamSource source(int episode) => HlsStreamSource(
    id: line,
    name: 'Fixture',
    m3u8Url:
        'https://media.example.org/$episode/master.m3u8?signature=$signature',
    headers: {'User-Agent': header},
  );

  @override
  Future<WatchSession> resolveWatch(
    String watchUrl, {
    AudioTrack lang = AudioTrack.sub,
    String animeSlug = '',
  }) async {
    final episode = int.parse(watchUrl);
    requests.add(episode);
    if (gates.remove(episode) case final gate?) await gate.future;
    return WatchSession(
      animeSlug: animeSlug,
      watchUrl: watchUrl,
      enTitle: 'Series',
      jpTitle: '',
      episodeNumber: episode,
      episodeTitle: 'Episode',
      lang: lang,
      nativeSources: [source(episode)],
    );
  }
}

class _Media extends Fake implements Dio {
  int count = 3;
  String segmentSignature = 'sensitive', bandwidth = '100', duration = '5';
  bool encrypted = false;
  bool live = false;
  final visits = <String>[];
  Completer<void>? writing;
  final tokens = <CancelToken>[];

  String get playlist => [
    '#EXTM3U',
    if (encrypted) '#EXT-X-KEY:METHOD=AES-128,URI="key?signature=secret"',
    for (var i = 0; i < count; i++) ...[
      '#EXTINF:$duration,',
      '$i.ts?signature=$segmentSignature',
    ],
    if (!live) '#EXT-X-ENDLIST',
  ].join('\n');

  String data(Uri uri) {
    if (uri.path.endsWith('/master.m3u8')) {
      return '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=$bandwidth\nindex.m3u8';
    }
    if (uri.path.endsWith('/index.m3u8')) return playlist;
    visits.add(uri.path);
    return uri.path.endsWith('/key') ? '0123456789abcdef' : 'chunk-${uri.path}';
  }

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    final body = this.data(Uri.parse(path));
    return Response<T>(
      requestOptions: RequestOptions(path: path),
      statusCode: 200,
      data:
          (T == ResponseBody ? ResponseBody.fromString(body, 200) : body) as T,
    );
  }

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
    final uri = Uri.parse(urlPath);
    final value = this.data(uri);
    final gate = writing;
    if (gate != null &&
        uri.path.startsWith('/1/') &&
        !uri.path.endsWith('/0.ts') &&
        !uri.path.endsWith('/1.ts')) {
      // Emulate a platform write already scheduled at cancellation.
      tokens.add(cancelToken!);
      await gate.future;
    }
    await File(
      savePath as String,
    ).writeAsString(cancelToken!.isCancelled ? 'partial' : value);
    return Response(requestOptions: RequestOptions(path: urlPath));
  }

  @override
  void close({bool force = false}) {}
}

class _Library extends SourceLibrary {
  @override
  int revision = 0;

  @override
  bool isEnabled(String sourceId) => true;
}

class _Subscription extends SubscriptionDownload {
  _Subscription(this.media, this.resolver) : super(_Library(), WatchNetwork());
  final _Media media;
  final _Resolver resolver;
  String provider = 'site-a';

  @override
  Stream<(HlsStreamSource, String)> candidates(
    DownloadTaskRecord task,
    CancelToken token,
  ) async* {
    yield (resolver.source(task.episodeNumber), provider);
  }

  @override
  Dio mediaClient(CancelToken token) => media;

  @override
  Future<void> checkFiles(Iterable<String> urls, CancelToken token) async {}

  @override
  void dispose() {
    library.dispose();
    super.dispose();
  }
}

Future<void> _until(bool Function() ready) async {
  for (var i = 0; i < 500; i++) {
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 8));
  }
  fail('Download did not reach expected state');
}

class _Lab {
  final root = Directory.systemTemp.createTempSync('shiori-pause-');
  final store = _Store();
  int rootRequests = 0;
  final resolver = _Resolver();
  final media = _Media();
  late _Subscription subscription;
  late HlsDownloadManager manager = create();

  _Lab() {
    addTearDown(() async {
      manager.dispose();
      if (await root.exists()) await root.delete(recursive: true);
    });
  }

  HlsDownloadManager create() => HlsDownloadManager(
    resolver: resolver,
    subscriptions: subscription = _Subscription(media, resolver),
    store: store,
    dio: media,
    rootDirProvider: () async {
      rootRequests++;
      return root;
    },
  );

  Future<DownloadTaskRecord> add(int episode, {bool subscribed = false}) =>
      manager.enqueueEpisode(
        animeSlug: subscribed ? 'bgm:12' : 'show',
        enTitle: 'Series',
        jpTitle: '',
        infoUrl: '',
        posterUrl: '',
        audio: AudioTrack.sub,
        episode: EpisodeItem(
          number: episode,
          title: 'Episode',
          watchUrl: subscribed ? bangumiWatchUrl(12, 100, episode) : '$episode',
        ),
      );

  Future<int> batch(List<int> episodes, {int? chapter}) =>
      manager.enqueueEpisodes(
        animeSlug: chapter == null ? 'show' : 'bgm:12',
        enTitle: 'Series',
        jpTitle: '',
        sourceAliases: const ['Series', ' Other ', 'Other'],
        infoUrl: '',
        posterUrl: '',
        audio: AudioTrack.sub,
        episodes: [
          for (final number in episodes)
            EpisodeItem(
              number: number,
              title: 'Episode',
              watchUrl: chapter == null
                  ? '$number'
                  : bangumiWatchUrl(12, chapter, number),
            ),
        ],
      );

  DownloadTaskRecord row(String id) =>
      manager.allTasks.singleWhere((t) => t.id == id);

  Future<DownloadTaskRecord> done(String id) async {
    await _until(
      () => store.loadDownloads().any((t) => t.id == id && t.isCompleted),
    );
    return row(id);
  }

  // Stop on the last segment notification before the local index is committed.
  Future<DownloadTaskRecord> paused({bool subscribed = false}) async {
    final interrupted = Completer<void>();
    void check() {
      final record = manager.allTasks.single;
      if (record.status == DownloadStatus.downloading &&
          record.downloadedSegments == media.count) {
        manager.removeListener(check);
        interrupted.complete(manager.pauseTask(record.id));
      }
    }

    manager.addListener(check);
    final task = await add(1, subscribed: subscribed);
    await interrupted.future.timeout(const Duration(seconds: 4));
    expect(row(task.id).isPaused, isTrue);
    return row(task.id);
  }
}

void main() {
  test(
    'a selection commits once without starting other selected episodes',
    () async {
      final lab = _Lab();
      final manager = lab.manager;
      final gate = lab.resolver.gates[1] = Completer<void>();
      await lab.batch([for (var i = 1; i <= 200; i++) i]);
      final selection = manager.allTasks.toList()
        ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      var changes = 0;
      manager.libraryChanges.addListener(() => changes++);

      Future<void> once(
        Future<void> Function(Iterable<DownloadTaskRecord>) action,
      ) async {
        final writes = lab.store.writes;
        changes = 0;
        await action([...selection, ...selection]);
        expect(lab.store.writes - writes, 1);
      }

      final save = lab.store.saving = Completer<void>();
      final pause = once(manager.pauseTasks);
      await _until(() => lab.store.saving == null);
      expect(manager.activeCount, 0);
      expect(lab.resolver.requests, [1]);
      save.complete();
      await pause;
      expect(changes, 1);
      expect(lab.store.loadDownloads().every((item) => item.isPaused), isTrue);
      gate.complete();

      final resumed = lab.resolver.gates[1] = Completer<void>();
      await once(manager.resumeTasks);
      expect(manager.activeCount, 200);
      expect(lab.resolver.requests, [1, 1]);
      await once(manager.cancelTasks);
      expect(manager.activeCount, 0);
      expect(changes, 1);
      resumed.complete();

      final retried = lab.resolver.gates[1] = Completer<void>();
      await once(manager.retryTasks);
      expect(manager.activeCount, 200);
      await once(manager.deleteTasks);
      expect(changes, 1);
      expect(lab.resolver.requests, [1, 1, 1]);
      expect(lab.store.loadDownloads(), isEmpty);
      expect(manager.allTasks, isEmpty);
      retried.complete();
    },
  );

  test(
    'selection rechecks chapter, creation time and current status',
    () async {
      final lab = _Lab();
      final gate = lab.resolver.gates[2] = Completer<void>();
      final first = await lab.add(2);
      final previous = await lab.add(1, subscribed: true);
      await lab.batch([1], chapter: 101);
      final replacement = lab.row(previous.id);
      final changed = DownloadTaskRecord.fromJson({
        ...replacement.toJson(),
        'createdAtMs': previous.createdAtMs,
      });
      final moved = DownloadTaskRecord.fromJson({
        ...replacement.toJson(),
        'watchUrl': previous.watchUrl,
      });
      final stale = [previous, changed, moved];
      final before = lab.store.writes;
      await lab.manager.pauseTasks(stale);
      await lab.manager.deleteTasks(stale);
      await lab.manager.retryTasks([replacement]);
      expect(lab.store.writes, before);
      expect(lab.row(replacement.id), same(replacement));
      await lab.manager.pauseTasks([replacement]);
      await lab.manager.retryTasks([replacement]);
      expect(lab.row(replacement.id).isPaused, isTrue);
      expect(lab.row(first.id).isActive, isTrue);
      await lab.manager.deleteTasks([replacement, first]);
      gate.complete();
    },
  );

  test(
    'failed selected resumes roll back together without network requests',
    () async {
      final lab = _Lab();
      final gate = lab.resolver.gates[1] = Completer<void>();
      await lab.batch([1, 2, 3]);
      await lab.manager.pauseTasks(lab.manager.allTasks);
      var changes = 0;
      lab.manager.libraryChanges.addListener(() => changes++);
      final before = lab.store.writes;
      lab.store.failNext = true;
      await expectLater(
        lab.manager.resumeTasks(lab.manager.allTasks),
        throwsA(isA<FileSystemException>()),
      );
      expect(lab.store.writes - before, 1);
      expect(changes, 1);
      expect(lab.manager.allTasks.every((item) => item.isPaused), isTrue);
      expect(lab.store.loadDownloads().every((item) => item.isPaused), isTrue);
      expect(lab.resolver.requests, [1]);
      gate.complete();
    },
  );

  test(
    'one root lookup for selected files and a failed save permits retry',
    () async {
      final lab = _Lab();
      await lab.batch([1, 2, 3]);
      await lab.done(DownloadTaskRecord.taskId('show', 3, AudioTrack.sub));
      final selected = lab.manager.allTasks
          .where((item) => item.episodeNumber != 2)
          .toList();
      final retained = lab.manager.allTasks.singleWhere(
        (item) => item.episodeNumber == 2,
      );
      final before = lab.store.writes;
      lab.rootRequests = 0;
      lab.store.failNext = true;
      await expectLater(
        lab.manager.deleteTasks(selected),
        throwsA(isA<FileSystemException>()),
      );
      expect(lab.rootRequests, 1);
      expect(lab.store.writes - before, 1);
      expect(lab.manager.completedCount, 1);
      for (final item in selected) {
        expect(lab.row(item.id).status, DownloadStatus.failed);
        expect(await Directory(item.localDirPath).exists(), isFalse);
      }
      await lab.manager.deleteTasks(selected);
      expect(lab.store.loadDownloads().single.id, retained.id);
      expect(await File(retained.localPlaylistPath).exists(), isTrue);
    },
  );

  test(
    'deleting as the shelf restores still removes the saved files',
    () async {
      final lab = _Lab();
      final saved = await lab.done((await lab.add(1)).id);
      lab.manager.dispose();
      lab.manager = lab.create();
      await Future.wait([
        lab.manager.loadPersisted(),
        lab.manager.deleteTask(saved.id),
      ]);
      expect(lab.manager.allTasks, isEmpty);
      expect(lab.store.loadDownloads(), isEmpty);
      expect(await Directory(saved.localDirPath).exists(), isFalse);
    },
  );

  testWidgets(
    'a failed preferences write cannot start or restore an unsaved job',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/shared_preferences');
      final messenger = tester.binding.defaultBinaryMessenger;
      SharedPreferences.resetStatic();
      var throwOnWrite = false;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'getAll' => <String, Object>{},
          'setString' when throwOnWrite => throw PlatformException(code: 'IO'),
          'setString' => false,
          _ => throw StateError('Unexpected preferences operation'),
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        SharedPreferences.resetStatic();
      });
      final store = LocalShelfStore();
      await store.init();
      final resolver = _Resolver();
      final manager = HlsDownloadManager(
        resolver: resolver,
        store: store,
        dio: _Media(),
      );
      addTearDown(manager.dispose);
      for (final shouldThrow in [false, true]) {
        throwOnWrite = shouldThrow;
        await expectLater(
          manager.enqueueEpisode(
            animeSlug: 'series',
            infoUrl: '',
            enTitle: '',
            jpTitle: '',
            posterUrl: '',
            episode: const EpisodeItem(
              number: 1,
              title: 'Part one',
              watchUrl: '1',
            ),
            audio: AudioTrack.sub,
          ),
          throwsStateError,
        );
        expect(resolver.requests, isEmpty);
        expect(manager.allTasks, isEmpty);
        await manager.loadPersisted();
        expect(manager.allTasks, isEmpty);
      }
    },
  );

  test(
    'a large batch writes and publishes once, skipping existing tasks',
    () async {
      final lab = _Lab();
      await lab.done((await lab.add(1)).id);
      final pausedGate = lab.resolver.gates[2] = Completer<void>();
      final paused = await lab.add(2);
      await lab.manager.pauseTask(paused.id);
      pausedGate.complete();
      final gate = lab.resolver.gates[3] = Completer<void>();
      await lab.add(3);
      await _until(() => lab.resolver.requests.contains(3));
      final cancelled = await lab.add(4);
      await lab.manager.cancelTask(cancelled.id);
      final before = lab.store.writes;
      var changes = 0;
      lab.manager.libraryChanges.addListener(() => changes++);
      final selected = [for (var i = 1; i <= 153; i++) i, 4, 5];
      expect(await lab.batch(selected), 150);
      expect(await lab.batch(selected), 0);
      expect(await lab.batch([]), 0);
      expect(lab.store.writes - before, 1);
      expect(changes, 1);
      expect(lab.store.loadDownloads(), hasLength(153));
      expect(lab.row(paused.id).isPaused, isTrue);
      final retry = lab.row(cancelled.id);
      expect(retry.status, DownloadStatus.queued);
      expect(retry.createdAtMs, cancelled.createdAtMs);
      expect(retry.sourceAliases, ['Series', 'Other']);
      expect(lab.manager.activeCount, 151);
      expect(lab.manager.completedCount, 1);
      expect(lab.resolver.requests, [1, 2, 3]);
      gate.complete();
    },
  );

  test('failed batch saves roll back without starting a worker', () async {
    final lab = _Lab();
    lab.store.failNext = true;
    await expectLater(
      lab.batch([1, 2, 3]),
      throwsA(isA<FileSystemException>()),
    );
    expect(lab.manager.allTasks, isEmpty);
    expect(lab.store.loadDownloads(), isEmpty);
    expect(lab.resolver.requests, isEmpty);
    expect(await lab.batch([3, 1, 2]), 3);
    await lab.done(DownloadTaskRecord.taskId('show', 2, AudioTrack.sub));
    expect(lab.resolver.requests, [3, 1, 2]);
  });

  test(
    'a replacement chapter never inherits a paused chapter identity',
    () async {
      final lab = _Lab();
      final old = await lab.paused(subscribed: true);
      expect(await lab.batch([1], chapter: 0), 0);
      expect(await lab.batch([1], chapter: 101), 1);
      final fresh = await lab.done(old.id);
      expect(fresh.watchUrl, bangumiWatchUrl(12, 101, 1));
      expect(fresh.createdAtMs, greaterThan(old.createdAtMs));
      expect(lab.media.visits, hasLength(6));
    },
  );

  test(
    'a failed chapter replacement keeps the old queued job runnable',
    () async {
      final lab = _Lab();
      final gate = lab.resolver.gates[2] = Completer<void>();
      await lab.add(2);
      final old = await lab.add(1, subscribed: true);
      lab.store.failNext = true;
      await expectLater(
        lab.batch([1], chapter: 101),
        throwsA(isA<FileSystemException>()),
      );
      expect(lab.row(old.id).status, DownloadStatus.queued);
      gate.complete();
      final ready = await lab.done(old.id);
      expect(ready.watchUrl, old.watchUrl);
      expect(ready.createdAtMs, old.createdAtMs);
      expect(lab.media.visits, hasLength(6));
    },
  );

  test('conflicting chapters fail before any batch entry is saved', () async {
    final lab = _Lab();
    await expectLater(
      lab.manager.enqueueEpisodes(
        animeSlug: 'bgm:12',
        enTitle: 'Series',
        jpTitle: '',
        infoUrl: '',
        posterUrl: '',
        audio: AudioTrack.sub,
        episodes: [
          for (final chapter in [100, 0, 101])
            EpisodeItem(
              number: 1,
              title: 'Episode',
              watchUrl: bangumiWatchUrl(12, chapter, 1),
            ),
        ],
      ),
      throwsArgumentError,
    );
    expect(lab.store.writes, 0);
    expect(lab.manager.allTasks, isEmpty);
  });
  test(
    'pausing queued and resolving episodes lets the next one start',
    () async {
      final lab = _Lab();
      final gate = lab.resolver.gates[1] = Completer<void>();
      final first = await lab.add(1),
          second = await lab.add(2),
          third = await lab.add(3);
      final manager = lab.manager;
      expect(lab.row(second.id).status, DownloadStatus.queued);
      await manager.pauseTask(second.id);
      await manager.pauseTask(first.id);
      await lab.done(third.id);
      expect(manager.activeCount, 0);
      expect(lab.resolver.requests, [1, 3]);
      gate.complete();
      await Future.wait([
        manager.resumeTask(second.id),
        manager.resumeTask(second.id),
      ]);
      await lab.done(second.id);
      expect(lab.resolver.requests, [1, 3, 2]);
      expect(lab.row(first.id).isPaused, isTrue);
      await manager.cancelTask(first.id);
      await manager.resumeTask(first.id);
      expect(lab.row(first.id).status, DownloadStatus.canceled);
      await manager.retryTask(first.id);
      await lab.done(first.id);
      expect(lab.resolver.requests, [1, 3, 2, 1]);
    },
  );

  test(
    'late writes never block another episode or count as complete on resume',
    () async {
      final lab = _Lab();
      lab.media.count = 6;
      final gate = lab.media.writing = Completer<void>();
      final first = await lab.add(1);
      await _until(() => lab.media.tokens.length == 4);
      await lab.manager.pauseTask(first.id);
      expect(lab.media.tokens.every((token) => token.isCancelled), isTrue);
      final saved = lab.store.loadDownloads().single;
      expect(saved.isPaused, isTrue);
      expect(saved.isActive, isFalse);
      expect(saved.downloadedSegments, 2);
      expect(saved.progress, closeTo(1 / 3, .0001));
      expect(lab.store.saved, isNot(contains('signature=')));
      await lab.manager.resumeTask(first.id);
      expect(lab.row(first.id).status, DownloadStatus.queued);
      await lab.done((await lab.add(2)).id);
      expect(lab.resolver.requests, [1, 2]);
      gate.complete();
      final ready = await lab.done(first.id);
      final directory = Directory(ready.localDirPath);
      for (var i = 0; i < 6; i++) {
        expect(
          lab.media.visits.where((p) => p == '/1/$i.ts'),
          hasLength(i < 2 ? 1 : 2),
        );
        expect(
          File.fromUri(
            directory.uri.resolve('seg_0000$i.ts'),
          ).readAsStringSync(),
          'chunk-/1/$i.ts',
        );
      }
      expect(
        ready.bytesDownloaded,
        directory.listSync().whereType<File>().fold<int>(
          0,
          (v, file) => v + file.lengthSync(),
        ),
      );
    },
  );

  test('restart keeps a paused task but cannot trust old files', () async {
    final lab = _Lab();
    final task = await lab.paused();
    lab.manager.dispose();
    lab.manager = lab.create();
    await lab.manager.loadPersisted();
    expect(lab.row(task.id).isPaused, isTrue);
    expect(lab.manager.activeTasks, isEmpty);
    await lab.manager.resumeTask(task.id);
    await lab.done(task.id);
    expect(lab.media.visits, hasLength(6));
  });

  for (final change in [
    'line',
    'address',
    'headers',
    'master',
    'playlist',
    'signature',
  ]) {
    test('a changed $change invalidates previous segments', () async {
      final lab = _Lab();
      final task = await lab.paused();
      switch (change) {
        case 'line':
          lab.resolver.line = 'other';
        case 'address':
          lab.resolver.signature = 'renewed';
        case 'headers':
          lab.resolver.header = 'changed';
        case 'master':
          lab.media.bandwidth = '200';
        case 'playlist':
          lab.media.duration = '8';
        case 'signature':
          lab.media.segmentSignature = 'changed';
      }
      await lab.manager.resumeTask(task.id);
      await lab.done(task.id);
      expect(lab.media.visits, hasLength(6));
      expect(lab.store.saved, isNot(contains('signature=')));
    });
  }

  for (final change in ['none', 'provider', 'revision']) {
    test('subscription checkpoint with $change change', () async {
      final lab = _Lab();
      final task = await lab.paused(subscribed: true);
      if (change == 'provider') lab.subscription.provider = 'site-b';
      if (change == 'revision') {
        (lab.subscription.library as _Library).revision++;
      }
      await lab.manager.resumeTask(task.id);
      final ready = await lab.done(task.id);
      expect(ready.fromSubscription, isTrue);
      expect(lab.media.visits, hasLength(change == 'none' ? 3 : 6));
    });
  }

  test('resolver errors never copy credentials into the shelf', () async {
    final lab = _Lab();
    final gate = lab.resolver.gates[1] = Completer<void>();
    await lab.add(1);
    await _until(() => lab.resolver.requests.isNotEmpty);
    gate.completeError(
      StateError('https://media.example.org/?signature=sensitive'),
    );
    await _until(
      () => lab.store.loadDownloads().single.status == DownloadStatus.failed,
    );
    expect(lab.store.saved, isNot(contains('sensitive')));
  });

  test('a modified segment of equal length is downloaded again', () async {
    final lab = _Lab();
    final task = await lab.paused();
    final file = File.fromUri(
      Directory(task.localDirPath).uri.resolve('seg_00000.ts'),
    );
    final size = await file.length();
    await file.writeAsString('x' * size);
    await file.setLastModified(DateTime.now().add(const Duration(minutes: 1)));
    await lab.manager.resumeTask(task.id);
    await lab.done(task.id);
    expect(lab.media.visits, hasLength(4));
    expect(await file.readAsString(), 'chunk-/1/0.ts');
  });

  test(
    'missing and replaced files are refreshed without following links',
    () async {
      final lab = _Lab();
      final task = await lab.paused();
      final directory = Directory(task.localDirPath);
      final absent = File.fromUri(directory.uri.resolve('seg_00000.ts'));
      final linked = File.fromUri(directory.uri.resolve('seg_00001.ts'));
      final external = await File.fromUri(
        lab.root.uri.resolve('external'),
      ).writeAsString('keep');
      await absent.delete();
      await linked.delete();
      await Link(linked.path).create(external.path);
      await lab.manager.resumeTask(task.id);
      await lab.done(task.id);
      expect(lab.media.visits, hasLength(5));
      expect(await external.readAsString(), 'keep');
      expect(await linked.readAsString(), 'chunk-/1/1.ts');
    },
    skip: Platform.isWindows,
  );

  test('pausing encrypted transfers discards incomplete cache keys', () async {
    final lab = _Lab();
    lab.media.encrypted = true;
    final task = await lab.paused();
    final key = File.fromUri(
      Directory(task.localDirPath).uri.resolve('key_0.bin'),
    );
    await _until(() => !key.existsSync());
    expect(lab.store.saved, isNot(contains('secret')));
    await lab.manager.resumeTask(task.id);
    await lab.done(task.id);
    expect(lab.media.visits, hasLength(8));
    expect(key.existsSync(), isTrue);
  });

  test(
    'a moving playlist cannot reuse an apparently unchanged window',
    () async {
      final lab = _Lab();
      lab.media.live = true;
      final task = await lab.paused();
      await lab.manager.resumeTask(task.id);
      await lab.done(task.id);
      expect(lab.media.visits, hasLength(6));
    },
  );

  test(
    'a delayed save and rapid resume do not resurrect deleted episodes',
    () async {
      final lab = _Lab();
      final gate = lab.resolver.gates[1] = Completer<void>();
      final task = await lab.add(1);
      final save = lab.store.saving = Completer<void>();
      final pause = lab.manager.pauseTask(task.id);
      await _until(() => lab.store.saving == null);
      final resume = lab.manager.resumeTask(task.id);
      final remove = lab.manager.deleteTask(task.id);
      save.complete();
      await Future.wait([pause, resume, remove]);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(lab.manager.allTasks, isEmpty);
      expect(lab.store.loadDownloads(), isEmpty);
      expect(lab.resolver.requests, [1]);
    },
  );
}
