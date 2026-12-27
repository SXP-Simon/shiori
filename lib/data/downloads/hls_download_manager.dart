import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/subscription_download.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';

/// Pure Dart HLS offline cache & download manager.
///
/// Resolves an episode's HLS playlist, downloads encryption keys / init maps /
/// media segments in bounded parallel batches, rewrites a local `index.m3u8`
/// referencing relative local files, and downloads `.vtt` subtitles alongside
/// it so [TheaterScreen] can play cached episodes completely offline.
class HlsDownloadManager extends ChangeNotifier {
  HlsDownloadManager({
    required StreamResolver resolver,
    required LocalShelfStore store,
    Dio? dio,
    SubscriptionDownload? subscriptions,
    Future<Directory> Function()? rootDirProvider,
  }) : _resolver = resolver,
       _store = store,
       _subscriptions = subscriptions,
       _ownsDio = dio == null,
       _dio = dio ?? _mediaClient(subscriptions),
       _rootDirProvider = rootDirProvider;

  static Dio _mediaClient(SubscriptionDownload? subscriptions) {
    final options = BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      followRedirects: true,
    );
    return subscriptions?.legacyMediaClient(options) ?? Dio(options);
  }

  final SubscriptionDownload? _subscriptions;
  final StreamResolver _resolver;
  final LocalShelfStore _store;
  final Dio _dio;
  final bool _ownsDio;
  bool _disposed = false;
  final Future<Directory> Function()? _rootDirProvider;
  final _usesRelativePaths = defaultTargetPlatform == TargetPlatform.iOS;

  static const _playlistName = 'index.m3u8';
  static final _subtitleName = RegExp(r'^sub_[0-9]+\.vtt$');

  final Map<String, DownloadTaskRecord> _tasks = <String, DownloadTaskRecord>{};
  final Queue<String> _queue = Queue<String>();
  final Map<String, CancelToken> _cancelTokens = <String, CancelToken>{};
  final _writers = <String, Completer<void>>{};
  final _deletions = <String, Future<void>>{};
  Future<void>? _restoring;
  bool _runningWorker = false;

  // Views which only show availability or counts don't need segment progress.
  final _changes = ValueNotifier<int>(0);
  Listenable get libraryChanges => _changes;

  List<DownloadTaskRecord>? _ordered;
  ({int active, int completed, int bytes})? _counts;

  int get totalCount => _tasks.length;
  int get activeCount => (_counts ??= _countTasks()).active;
  int get completedCount => (_counts ??= _countTasks()).completed;
  int get totalCachedBytes => (_counts ??= _countTasks()).bytes;

  ({int active, int completed, int bytes}) _countTasks() {
    var active = 0;
    var completed = 0;
    var bytes = 0;
    for (final task in _tasks.values) {
      if (task.isActive) active++;
      if (task.isCompleted) {
        completed++;
        bytes += task.bytesDownloaded;
      }
    }
    return (active: active, completed: completed, bytes: bytes);
  }

  List<DownloadTaskRecord> get allTasks => _ordered ??= List.unmodifiable(
    _tasks.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs)),
  );

  List<DownloadTaskRecord> get activeTasks =>
      _tasks.values.where((t) => t.isActive).toList()
        ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));

  int activeCountFor(String slug) =>
      _tasks.values.where((t) => t.isActive && t.animeSlug == slug).length;

  List<DownloadTaskRecord> get completedTasks =>
      allTasks.where((t) => t.isCompleted).toList();

  void _setTask(String id, DownloadTaskRecord? task) {
    final old = _tasks[id];
    if (task == null) {
      _tasks.remove(id);
    } else {
      _tasks[id] = task;
    }
    _ordered = null;
    if (old?.status != task?.status || task?.isCompleted == true) {
      _counts = null;
    }
  }

  void _publish({bool progressOnly = false}) {
    if (_disposed) return;
    if (!progressOnly) _changes.value++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _queue.clear();
    for (final token in _cancelTokens.values) {
      token.cancel();
    }
    if (_ownsDio) _dio.close(force: true);
    _subscriptions?.dispose();
    _changes.dispose();
    super.dispose();
  }

  String get formattedTotalSize {
    final bytes = totalCachedBytes;
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  DownloadTaskRecord? taskFor(
    String slug,
    int episodeNumber,
    AudioTrack audio, {
    String? watchUrl,
  }) {
    final id = DownloadTaskRecord.taskId(slug, episodeNumber, audio);
    final task = _tasks[id];
    return task != null && task.matchesWatchUrl(watchUrl) ? task : null;
  }

  DownloadTaskRecord? completedTaskFor({
    required String slug,
    required int episodeNumber,
    required AudioTrack audio,
    String? watchUrl,
  }) {
    final exact = taskFor(slug, episodeNumber, audio, watchUrl: watchUrl);
    if (exact != null && _isPlaylistReady(exact)) {
      return exact;
    }
    if (watchUrl != null &&
        watchUrl.isNotEmpty &&
        (episodeNumber <= 0 || slug.trim().isEmpty)) {
      for (final t in _tasks.values) {
        if (t.watchUrl == watchUrl &&
            (slug.trim().isEmpty || t.animeSlug == slug.trim()) &&
            (episodeNumber <= 0 || t.episodeNumber == episodeNumber) &&
            t.audio == audio &&
            _isPlaylistReady(t)) {
          return t;
        }
      }
    }
    return null;
  }

  bool isEpisodeCached(
    String slug,
    int episodeNumber,
    AudioTrack audio, {
    String? watchUrl,
  }) =>
      completedTaskFor(
        slug: slug,
        episodeNumber: episodeNumber,
        audio: audio,
        watchUrl: watchUrl,
      ) !=
      null;

  Set<int> cachedEpisodesFor(String slug, AudioTrack audio) {
    final out = <int>{};
    for (final t in _tasks.values) {
      if (t.animeSlug == slug && t.audio == audio && _isPlaylistReady(t)) {
        out.add(t.episodeNumber);
      }
    }
    return out;
  }

  bool _isPlaylistReady(DownloadTaskRecord record) {
    if (!record.isCompleted) return false;
    try {
      return File(record.localPlaylistPath).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// Share an in-flight restore, but allow a later explicit reload.
  Future<void> loadPersisted() => _restoring ??= Future<void>.microtask(
    _restoreDownloads,
  ).whenComplete(() => _restoring = null);

  Future<void> _restoreDownloads() async {
    // Jobs already running in this session own their records, even if a
    // worker finishes or removes one while its old playlist is being checked.
    final live = {
      for (final task in _tasks.values)
        if (task.isActive || _deletions.containsKey(task.id)) task.id,
    };
    final loaded = _store.loadDownloads();
    Directory? storageRoot;
    if (_usesRelativePaths &&
        loaded.any((task) => task.localDirPath.isNotEmpty)) {
      try {
        storageRoot = await _resolveStorageRoot(create: false);
      } on Exception {
        // Offline storage can be unavailable without preventing startup.
      }
    }
    final restored = <String, DownloadTaskRecord>{};
    const batchSize = 8;
    for (var i = 0; i < loaded.length; i += batchSize) {
      final batch = loaded.skip(i).take(batchSize);
      for (final task in await Future.wait(
        batch.map((task) => _checkRestoredTask(task, storageRoot)),
      )) {
        restored[task.id] = task;
      }
    }

    // Publish once, so synchronous readers never see a partial library.
    for (final id in live) {
      final task = _tasks[id];
      if (task == null) {
        restored.remove(id);
      } else {
        restored[id] = task;
      }
    }
    _tasks
      ..clear()
      ..addAll(restored);
    _ordered = null;
    _counts = null;
    _publish();
  }

  Future<DownloadTaskRecord> _checkRestoredTask(
    DownloadTaskRecord task,
    Directory? storageRoot,
  ) async {
    if (_usesRelativePaths) {
      task = await _restoreRelativePaths(task, storageRoot);
    }
    if (task.isActive) {
      return task.copyWith(
        status: DownloadStatus.failed,
        errorMessage: '应用退出导致中断，可点击重试',
      );
    }
    if (task.status != DownloadStatus.completed) return task;
    try {
      // The iOS restore has already verified the file in its current container.
      if (task.isCompleted &&
          (_usesRelativePaths || await File(task.localPlaylistPath).exists())) {
        return task;
      }
    } on FileSystemException {
      // Treat an inaccessible index like a missing one.
    } on ArgumentError {
      // An invalid saved path should not prevent other episodes loading.
    }
    return task.copyWith(
      status: DownloadStatus.failed,
      errorMessage: '本地播放列表已丢失，可点击重试',
    );
  }

  // The iOS container can move on update or restore. Accept the relative
  // layout and the matching suffix of old absolute paths, without opening
  // those old paths. Slug, episode and audio determine the owned directory.
  DownloadTaskRecord _relativePaths(DownloadTaskRecord task) {
    final directory = _episodeDirectoryName(task);
    final subtitles = <CachedSubtitle>[];
    for (final subtitle in task.subtitles) {
      final name = subtitle.localPath.split('/').last;
      if (!_subtitleName.hasMatch(name)) continue;
      final path = _relativePath(subtitle.localPath, '$directory/$name');
      if (path.isNotEmpty) {
        subtitles.add(
          CachedSubtitle(
            label: subtitle.label,
            lang: subtitle.lang,
            localPath: path,
          ),
        );
      }
    }
    return task.copyWith(
      localDirPath: _relativePath(task.localDirPath, directory),
      localPlaylistPath: _relativePath(
        task.localPlaylistPath,
        '$directory/$_playlistName',
      ),
      subtitles: subtitles,
    );
  }

  String _relativePath(String path, String expected) =>
      path == expected || (path.startsWith('/') && path.endsWith('/$expected'))
      ? expected
      : '';

  Future<DownloadTaskRecord> _restoreRelativePaths(
    DownloadTaskRecord task,
    Directory? root,
  ) async {
    final relative = _relativePaths(task);
    final unavailable = relative.copyWith(
      localPlaylistPath: '',
      subtitles: const [],
    );
    if (root == null || relative.localDirPath.isEmpty) return unavailable;

    try {
      final directory = _episodeDirectory(root, task);
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return unavailable;
      }

      Future<String> existingFile(String path) async {
        if (path.isEmpty) return '';
        final file = File.fromUri(root.uri.resolve(path));
        return await FileSystemEntity.type(file.path, followLinks: false) ==
                FileSystemEntityType.file
            ? file.path
            : '';
      }

      final playlist = await existingFile(relative.localPlaylistPath);
      final subtitles = <CachedSubtitle>[];
      for (final subtitle in relative.subtitles) {
        final path = await existingFile(subtitle.localPath);
        if (path.isNotEmpty) {
          subtitles.add(
            CachedSubtitle(
              label: subtitle.label,
              lang: subtitle.lang,
              localPath: path,
            ),
          );
        }
      }
      return task.copyWith(
        localDirPath: directory.path,
        localPlaylistPath: playlist,
        subtitles: subtitles,
      );
    } on Exception {
      return unavailable;
    }
  }

  Future<DownloadTaskRecord> enqueueEpisode({
    required String animeSlug,
    required String infoUrl,
    required String enTitle,
    required String jpTitle,
    List<String> sourceAliases = const [],
    required String posterUrl,
    String backdropUrl = '',
    required EpisodeItem episode,
    required AudioTrack audio,
  }) async {
    if (_restoring != null) await _restoring;
    final id = DownloadTaskRecord.taskId(animeSlug, episode.number, audio);
    final deletion = _deletions[id];
    if (deletion != null) await deletion;
    var existing = _tasks[id];
    // The queue key is a position, so a newly requested chapter may need
    // that same slot while its previous occupant is still resolving.
    if (existing != null &&
        existing.isActive &&
        !existing.matchesWatchUrl(episode.watchUrl)) {
      await cancelTask(id);
      final removing = _deletions[id];
      if (removing != null) await removing;
      existing = _tasks[id];
    }
    if (existing != null &&
        (existing.isActive ||
            existing.matchesWatchUrl(episode.watchUrl) &&
                _isPlaylistReady(existing))) {
      return existing;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final aliases = sourceAliases
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty && value.length <= 180)
        .toSet()
        .take(5)
        .toList();
    final record = DownloadTaskRecord(
      id: id,
      animeSlug: animeSlug,
      infoUrl: infoUrl,
      enTitle: enTitle,
      jpTitle: jpTitle,
      sourceAliases:
          audio == AudioTrack.dub ||
              listEquals(aliases, ({enTitle, jpTitle}..remove('')).toList())
          ? const []
          : List.unmodifiable(aliases),
      posterUrl: posterUrl,
      backdropUrl: backdropUrl,
      episodeNumber: episode.number,
      episodeTitle: episode.title,
      watchUrl: episode.watchUrl,
      audio: audio,
      status: DownloadStatus.queued,
      // A retry can be cancelled or fail before resolving a new playlist.
      // Keep ownership of the previous attempt's partial files until then.
      localDirPath: existing?.localDirPath ?? '',
      createdAtMs: existing?.createdAtMs ?? now,
      updatedAtMs: now,
    );
    _setTask(id, record);
    try {
      await _persist();
    } catch (_) {
      if (_tasks[id] == record) {
        _setTask(id, existing);
        _publish();
      }
      rethrow;
    }
    // A cancellation during the save takes precedence over starting work.
    if (_tasks[id] != record) return record;
    _queue.add(id);
    _publish();
    unawaited(_pumpQueue());
    return record;
  }

  Future<void> retryTask(String id) async {
    if (_restoring != null) await _restoring;
    final existing = _tasks[id];
    if (existing == null || _deletions.containsKey(id)) return;
    await enqueueEpisode(
      animeSlug: existing.animeSlug,
      infoUrl: existing.infoUrl,
      enTitle: existing.enTitle,
      jpTitle: existing.jpTitle,
      sourceAliases: existing.sourceAliases,
      posterUrl: existing.posterUrl,
      backdropUrl: existing.backdropUrl,
      episode: EpisodeItem(
        number: existing.episodeNumber,
        title: existing.episodeTitle,
        watchUrl: existing.watchUrl,
      ),
      audio: existing.audio,
    );
  }

  Future<void> cancelTask(String id) async {
    if (_restoring != null) await _restoring;
    _queue.remove(id);
    final token = _cancelTokens.remove(id);
    token?.cancel('用户取消下载');
    final existing = _tasks[id];
    if (existing != null && existing.isActive) {
      _setTask(
        id,
        existing.copyWith(
          status: DownloadStatus.canceled,
          errorMessage: '已取消',
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _persist();
      _publish();
    }
  }

  Future<void> deleteTask(String id) => _deletions.putIfAbsent(
    id,
    () => _deleteTask(id).whenComplete(() {
      _deletions.remove(id);
    }),
  );

  Future<void> _deleteTask(String id) async {
    await cancelTask(id);
    // Dio and file writes may still be unwinding after cancellation.
    final writer = _writers[id];
    if (writer != null) await writer.future;
    final record = _tasks[id];
    if (record == null || record.isActive) return;
    if (record.localDirPath.isNotEmpty) {
      // Only remove the directory belonging to this episode under our cache
      // root. A stored path may have gone stale when moving the app.
      final expected = _episodeDirectory(await _resolveStorageRoot(), record);
      if (_tasks[id] != record) return;
      final ownsDirectory = _usesRelativePaths
          ? _relativePath(
              record.localDirPath,
              _episodeDirectoryName(record),
            ).isNotEmpty
          : expected.absolute.uri ==
                Directory(record.localDirPath).absolute.uri;
      if (ownsDirectory &&
          FileSystemEntity.typeSync(expected.path, followLinks: false) ==
              FileSystemEntityType.directory) {
        // On failure leave the row in place so that deletion can be retried.
        await expected.delete(recursive: true);
      }
    }
    if (_tasks[id] == record) _setTask(id, null);
    await _persist();
    _publish();
  }

  Directory _episodeDirectory(Directory root, DownloadTaskRecord item) {
    if (FileSystemEntity.typeSync(root.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw FileSystemException('离线缓存根目录不能是链接', root.path);
    }
    return Directory.fromUri(root.uri.resolve(_episodeDirectoryName(item)));
  }

  String _episodeDirectoryName(DownloadTaskRecord task) {
    // The dot separates Bangumi folders from every valid legacy slug, e.g.
    // bgm:12 and the English catalogue's bgm_12 cannot overwrite each other.
    final subject = bangumiIdFromSlug(task.animeSlug);
    final slug = subject == null
        ? task.animeSlug.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')
        : 'bgm.$subject';
    return '${slug}_ep${task.episodeNumber}_${task.audio.name}';
  }

  Future<void> clearAllDownloads() async {
    if (_restoring != null) await _restoring;
    final ids = _tasks.keys.toList();
    // Register every deletion before a cancelled worker can start another job.
    _queue.clear();
    await Future.wait(ids.map(deleteTask));
  }

  Future<void> _pumpQueue() async {
    if (_disposed || _runningWorker) return;
    _runningWorker = true;
    try {
      while (_queue.isNotEmpty) {
        final id = _queue.removeFirst();
        final task = _tasks[id];
        if (task == null || task.status != DownloadStatus.queued) continue;
        await _executeDownload(task);
      }
    } finally {
      _runningWorker = false;
    }
  }

  Future<Directory> _resolveStorageRoot({bool create = true}) async {
    if (_rootDirProvider != null) {
      return _rootDirProvider();
    }
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}shiori_downloads',
    );
    if (create && !dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  // Start the resolver as soon as the queue publishes "resolving". Putting
  // this call in an async* body would defer it until after enqueue returned.
  Future<List<HlsStreamSource>> _legacySources(
    DownloadTaskRecord task,
    CancelToken cancel,
  ) async {
    if (!SubscriptionDownload.isMainlandTask(task)) {
      try {
        final result = await Future.any<WatchSession?>([
          _resolver.resolveWatch(
            task.watchUrl,
            lang: task.audio,
            animeSlug: task.animeSlug,
          ),
          cancel.whenCancel.then<WatchSession?>((_) => null),
        ]);
        // A site can redirect a missing episode to the first episode. Do not
        // cache its video under the requested episode or soundtrack.
        if (result == null ||
            result.episodeNumber != task.episodeNumber ||
            result.lang != task.audio ||
            result.animeSlug != task.animeSlug) {
          return const [];
        }
        return result.nativeSources;
      } catch (_) {
        if (_subscriptions?.supports(task) != true) rethrow;
      }
    }
    return const [];
  }

  Stream<(HlsStreamSource, String?)> _sourcesFor(
    DownloadTaskRecord task,
    CancelToken cancel,
    List<HlsStreamSource> legacy,
  ) async* {
    for (final src in legacy) {
      yield (src, null);
    }
    final subscriptions = _subscriptions;
    if (subscriptions == null || cancel.isCancelled) return;
    await for (final src in subscriptions.candidates(task, cancel)) {
      yield src;
    }
  }

  Future<void> _executeDownload(DownloadTaskRecord initial) async {
    final cancelToken = CancelToken();
    _cancelTokens[initial.id] = cancelToken;

    void update(DownloadTaskRecord next) {
      // A late segment or subtitle must not resurrect a cancelled task.
      if (cancelToken.isCancelled || _cancelTokens[next.id] != cancelToken) {
        return;
      }
      final progressOnly =
          next.status == DownloadStatus.downloading &&
          _tasks[next.id]?.status == DownloadStatus.downloading;
      _setTask(
        next.id,
        next.copyWith(updatedAtMs: DateTime.now().millisecondsSinceEpoch),
      );
      _publish(progressOnly: progressOnly);
    }

    bool usingSubscription = false;
    try {
      update(initial.copyWith(status: DownloadStatus.resolving));
      final legacy = await _legacySources(initial, cancelToken);
      await for (final (source, sourceId) in _sourcesFor(
        initial,
        cancelToken,
        legacy,
      )) {
        if (cancelToken.isCancelled) return;
        usingSubscription = sourceId != null;
        // Credential-free media requests never reuse the legacy pool. Revoking
        // this site stops its transfers, without cancelling unrelated tasks.
        final token = usingSubscription ? CancelToken() : cancelToken;
        final client = usingSubscription
            ? _subscriptions!.mediaClient(token)
            : null;
        void checkEnabled() {
          if (sourceId != null &&
              !_subscriptions!.library.isEnabled(sourceId)) {
            token.cancel();
          }
        }

        if (usingSubscription) {
          _subscriptions!.library.addListener(checkEnabled);
          unawaited(cancelToken.whenCancel.then((_) => token.cancel()));
          checkEnabled();
        }

        try {
          final urls = [
            source.m3u8Url,
            for (var i = 0; i < source.altOrigins.length; i++)
              if (source.alternateUrl(i) case final String url) url,
          ];
          for (final url in urls) {
            if (token.isCancelled) break;
            final ParsedHlsMediaPlaylist parsed;
            try {
              final resolved = await _fetchMediaPlaylist(
                url,
                subscriptionClient: client,
                headers: source.headers,
                cancelToken: token,
              );
              parsed = parseHlsMediaPlaylist(
                resolved.body,
                Uri.parse(resolved.playlistUrl),
              );
              if (parsed.segments.isEmpty) continue;
              if (usingSubscription) {
                SubscriptionDownload.checkOffline(parsed.rewrittenPlaylist);
                await _subscriptions!.checkFiles([
                  for (final item in parsed.auxFiles) item.remoteUrl,
                  for (final item in parsed.segments) item.remoteUrl,
                ], token);
              }
            } catch (_) {
              if (cancelToken.isCancelled) return;
              continue;
            }

            try {
              await _cacheEpisode(
                initial,
                source,
                parsed,
                update,
                token,
                sourceId: sourceId,
                subscriptionClient: client,
              );
              if (token.isCancelled) break;
              await _persist();
              return;
            } catch (error) {
              if (cancelToken.isCancelled) return;
              // Try the next site on a broken first batch. Do not silently
              // redownload an episode after it has made meaningful progress.
              if (!usingSubscription ||
                  (error is! DioException && error is! SourceFailure) ||
                  (_tasks[initial.id]?.downloadedSegments ?? 0) > 0) {
                rethrow;
              }
            }
          }
        } finally {
          if (usingSubscription) {
            _subscriptions!.library.removeListener(checkEnabled);
            token.cancel();
            client?.close(force: true);
          }
        }
      }
      if (cancelToken.isCancelled) return;
      throw StateError('该集暂无可缓存的原生 HLS 直连流');
    } catch (error) {
      if (cancelToken.isCancelled) return;
      final latest = _tasks[initial.id] ?? initial;
      update(
        latest.copyWith(
          status: DownloadStatus.failed,
          errorMessage:
              usingSubscription || SubscriptionDownload.isMainlandTask(initial)
              ? error is FileSystemException
                    ? 'FileSystemException'
                    : '该集暂无可缓存的原生 HLS 直连流'
              : error.toString().replaceFirst('Bad state: ', ''),
        ),
      );
      // The last persisted active state already restores as interrupted if
      // storage itself is unavailable.
      try {
        await _persist();
      } catch (_) {}
    } finally {
      _writers.remove(initial.id)?.complete();
      _cancelTokens.remove(initial.id);
    }
  }

  Future<void> _cacheEpisode(
    DownloadTaskRecord initial,
    HlsStreamSource chosenSource,
    ParsedHlsMediaPlaylist parsed,
    void Function(DownloadTaskRecord) update,
    CancelToken cancelToken, {
    required String? sourceId,
    required Dio? subscriptionClient,
  }) async {
    final root = await _resolveStorageRoot();
    if (cancelToken.isCancelled) return;
    final taskDir = _episodeDirectory(root, initial);
    _writers[initial.id] ??= Completer<void>();
    var current = initial.copyWith(
      status: DownloadStatus.downloading,
      fromSubscription: sourceId != null,
      localDirPath: taskDir.path,
      totalSegments: parsed.segments.length,
      downloadedSegments: 0,
      progress: 0,
    );
    // Record the directory before creating or replacing any files in it.
    update(current);
    await _persist();
    if (cancelToken.isCancelled) return;
    final type = FileSystemEntity.typeSync(taskDir.path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await taskDir.delete(recursive: true);
    } else if (type != FileSystemEntityType.notFound) {
      throw FileSystemException('离线缓存路径不是普通目录', taskDir.path);
    }
    if (cancelToken.isCancelled) return;
    await taskDir.create(recursive: true);
    if (cancelToken.isCancelled) return;

    final headers = chosenSource.headers;
    var totalBytes = 0;

    // 1. Download auxiliary assets (encryption keys & init maps)
    for (final aux in parsed.auxFiles) {
      if (cancelToken.isCancelled) return;
      final dest = '${taskDir.path}${Platform.pathSeparator}${aux.localName}';
      totalBytes += await _downloadFile(
        aux.remoteUrl,
        dest,
        mediaClient: subscriptionClient,
        isKey: aux.localName.startsWith('key_'),
        headers: headers,
        cancelToken: cancelToken,
      );
    }

    // 2. Download segments with bounded concurrency (4 workers)
    var doneCount = 0;
    var cursor = 0;
    const concurrency = 4;

    bool failed = false;
    Future<void> worker() async {
      while (!failed) {
        if (cancelToken.isCancelled) return;
        final idx = cursor++;
        if (idx >= parsed.segments.length) return;
        final seg = parsed.segments[idx];
        final dest = '${taskDir.path}${Platform.pathSeparator}${seg.localName}';
        final int size;
        try {
          size = await _downloadFile(
            seg.remoteUrl,
            dest,
            mediaClient: subscriptionClient,
            headers: headers,
            cancelToken: cancelToken,
          );
        } catch (_) {
          failed = true;
          rethrow;
        }
        if (cancelToken.isCancelled) return;
        doneCount++;
        totalBytes += size;
        if (doneCount == parsed.segments.length || doneCount % 3 == 0) {
          current = current.copyWith(
            downloadedSegments: doneCount,
            bytesDownloaded: totalBytes,
            progress: (doneCount / parsed.segments.length).clamp(0.0, 0.99),
          );
          update(current);
        }
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
    if (cancelToken.isCancelled) return;

    // 3. Write rewritten local index.m3u8
    final localPlaylistPath =
        '${taskDir.path}${Platform.pathSeparator}$_playlistName';
    await File(localPlaylistPath).writeAsString(parsed.rewrittenPlaylist);
    totalBytes += utf8.encode(parsed.rewrittenPlaylist).length;

    // 4. Download WebVTT subtitles locally
    final cachedSubs = <CachedSubtitle>[];
    for (var i = 0; i < chosenSource.subtitles.length; i++) {
      if (cancelToken.isCancelled) return;
      final sub = chosenSource.subtitles[i];
      try {
        final vtt =
            sub.vttData ??
            (sourceId == null
                ? await Future.any<String?>([
                    sub.loadVtt(_resolver.fetchSubtitleVtt),
                    cancelToken.whenCancel.then<String?>((_) => null),
                  ])
                : await _subscriptions!.library.subtitle(
                    sourceId,
                    sub.url,
                    cancelToken: cancelToken,
                  ));
        if (cancelToken.isCancelled) return;
        if (vtt != null && vtt.trim().isNotEmpty) {
          final subPath = '${taskDir.path}${Platform.pathSeparator}sub_$i.vtt';
          await File(subPath).writeAsString(vtt);
          totalBytes += utf8.encode(vtt).length;
          cachedSubs.add(
            CachedSubtitle(
              label: sub.label,
              lang: sub.lang,
              localPath: subPath,
            ),
          );
        }
      } catch (_) {}
    }

    if (cancelToken.isCancelled) return;
    current = current.copyWith(
      status: DownloadStatus.completed,
      progress: 1.0,
      downloadedSegments: parsed.segments.length,
      bytesDownloaded: totalBytes,
      localPlaylistPath: localPlaylistPath,
      subtitles: cachedSubs,
      errorMessage: '',
    );
    update(current);
  }

  Future<({String playlistUrl, String body})> _fetchMediaPlaylist(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
    Set<Uri>? parents,
    Dio? subscriptionClient,
  }) async {
    final seen = parents ?? <Uri>{};
    if (!seen.add(Uri.parse(url)) || seen.length > 12) {
      throw StateError('Invalid HLS playlist chain');
    }
    final String body;
    final Uri base;
    if (subscriptionClient == null) {
      final res = await _dio.get<String>(
        url,
        cancelToken: cancelToken,
        options: Options(headers: headers, responseType: ResponseType.plain),
      );
      body = res.data ?? '';
      base = res.redirects.fold<Uri>(
        Uri.parse(url),
        (current, hop) => current.resolveUri(hop.location),
      );
    } else {
      final res = await SubscriptionDownload.playlist(
        subscriptionClient,
        url,
        headers,
        cancelToken,
      );
      body = res.body;
      base = res.uri;
    }
    if (!body.contains('#EXTM3U')) {
      throw StateError('Invalid HLS playlist');
    }

    // Relative variants, keys and segments belong to the redirected location.
    // If this is a master playlist, select the highest-bandwidth stream variant.
    if (body.contains('#EXT-X-STREAM-INF')) {
      final variantUrl = selectBestHlsVariant(body, base);
      if (variantUrl != null) {
        return _fetchMediaPlaylist(
          variantUrl,
          headers: headers,
          cancelToken: cancelToken,
          parents: seen,
          subscriptionClient: subscriptionClient,
        );
      }
    }
    return (playlistUrl: base.toString(), body: body);
  }

  Future<int> _downloadFile(
    String url,
    String savePath, {
    Dio? mediaClient,
    bool isKey = false,
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (cancelToken.isCancelled) return 0;
      try {
        if (isKey && mediaClient != null) {
          final data = await SubscriptionDownload.mediaKey(
            mediaClient,
            url,
            headers,
            cancelToken,
          );
          if (cancelToken.isCancelled) return 0;
          await File(savePath).writeAsBytes(data);
          return data.length;
        }
        var effectiveHeaders = Map<String, String>.of(headers);
        Future<Response<dynamic>> download(String target) =>
            (mediaClient ?? _dio).download(
              target,
              savePath,
              // Cleanup belongs to the manager. A late cancellation callback
              // must not unlink a new attempt's segment at the same path.
              deleteOnError: false,
              cancelToken: cancelToken,
              options: Options(headers: effectiveHeaders),
            );
        final response = mediaClient == null
            ? await download(url)
            : (await SubscriptionDownload.sameOrigin(
                url,
                download,
                allowCrossOrigin: true,
                onCrossOrigin: () {
                  effectiveHeaders = {
                    for (final e in effectiveHeaders.entries)
                      if (e.key.toLowerCase() == 'user-agent') e.key: e.value,
                  };
                },
              )).response;
        // One asynchronous stat per segment. Missing files must be retried.
        var size = await File(savePath).length();
        if (mediaClient != null) {
          final type =
              response.headers.value('content-type')?.toLowerCase() ?? '';
          if (size == 0 ||
              type.contains('text/html') ||
              type.contains('application/json')) {
            throw const SourceFailure(SourceIssue.invalid);
          }
          if (!isKey && savePath.toLowerCase().endsWith('.ts') && size > 376) {
            final file = File(savePath);
            final probe = await file
                .openRead(0, 4096)
                .fold<BytesBuilder>(
                  BytesBuilder(copy: false),
                  (b, chunk) => b..add(chunk),
                );
            final tsOffset = findDisguisedMpegTsOffset(probe.takeBytes());
            if (tsOffset != null && tsOffset > 0) {
              final allBytes = await file.readAsBytes();
              final stripped = Uint8List.sublistView(allBytes, tsOffset);
              await file.writeAsBytes(stripped, flush: false);
              size = stripped.length;
            }
          }
        }
        return size;
      } catch (e) {
        lastError = e;
        if (cancelToken.isCancelled || attempt == 2 || e is SourceFailure) {
          rethrow;
        }
        if (mediaClient != null && e is DioException) {
          final status = e.response?.statusCode;
          if (e.error is SourceFailure || status != null && status < 500) {
            rethrow;
          }
        }
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    throw lastError ?? StateError('Download failed: $url');
  }

  Future<void> _persist() async {
    final tasks = allTasks;
    await _store.saveDownloads(
      _usesRelativePaths ? tasks.map(_relativePaths).toList() : tasks,
    );
  }
}

class HlsFileRef {
  const HlsFileRef({required this.remoteUrl, required this.localName});

  final String remoteUrl;
  final String localName;
}

class ParsedHlsMediaPlaylist {
  const ParsedHlsMediaPlaylist({
    required this.rewrittenPlaylist,
    required this.segments,
    required this.auxFiles,
  });

  final String rewrittenPlaylist;
  final List<HlsFileRef> segments;
  final List<HlsFileRef> auxFiles;
}

/// Picks the highest-bandwidth variant URI from an HLS master playlist.
String? selectBestHlsVariant(String masterPlaylist, Uri baseUri) {
  final lines = masterPlaylist
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .toList();

  int bestBw = -1;
  String? bestUrl;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
    final bw = bwMatch != null ? (int.tryParse(bwMatch.group(1)!) ?? 0) : 0;
    for (var j = i + 1; j < lines.length; j++) {
      final candidate = lines[j];
      if (candidate.isEmpty) continue;
      if (candidate.startsWith('#')) break;
      final resolved = baseUri.resolve(candidate).toString();
      if (bw >= bestBw) {
        bestBw = bw;
        bestUrl = resolved;
      }
      break;
    }
  }
  return bestUrl;
}

/// Parses an HLS media playlist, resolving all relative URIs and rewriting it
/// to reference local relative files (`seg_00001.ts`, `key_0.bin`, `map_0.mp4`).
ParsedHlsMediaPlaylist parseHlsMediaPlaylist(String body, Uri baseUri) {
  final lines = body.split(RegExp(r'\r?\n'));
  final rewritten = <String>[];
  final segments = <HlsFileRef>[];
  final auxFiles = <HlsFileRef>[];
  final auxByUrl = <String, String>{};
  final uriAttrRe = RegExp(r'URI="([^"]+)"');

  for (final rawLine in lines) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) {
      rewritten.add(rawLine);
      continue;
    }

    if (trimmed.startsWith('#EXT-X-KEY:') ||
        trimmed.startsWith('#EXT-X-MAP:')) {
      final match = uriAttrRe.firstMatch(trimmed);
      if (match != null) {
        final rawUri = match.group(1)!;
        final absUrl = baseUri.resolve(rawUri).toString();
        final isMap = trimmed.startsWith('#EXT-X-MAP:');
        final localName = auxByUrl.putIfAbsent(absUrl, () {
          final name = isMap
              ? 'map_${auxFiles.length}.mp4'
              : 'key_${auxFiles.length}.bin';
          auxFiles.add(HlsFileRef(remoteUrl: absUrl, localName: name));
          return name;
        });
        rewritten.add(
          trimmed.replaceFirst(match.group(0)!, 'URI="$localName"'),
        );
      } else {
        rewritten.add(trimmed);
      }
      continue;
    }

    if (trimmed.startsWith('#')) {
      rewritten.add(trimmed);
      continue;
    }

    // Media segment URI line
    final absUrl = baseUri.resolve(trimmed).toString();
    final idx = segments.length;
    final uriPath = Uri.tryParse(absUrl)?.path.toLowerCase() ?? '';
    final ext = uriPath.endsWith('.m4s')
        ? '.m4s'
        : uriPath.endsWith('.mp4')
        ? '.mp4'
        : '.ts';
    final localName = 'seg_${idx.toString().padLeft(5, '0')}$ext';
    segments.add(HlsFileRef(remoteUrl: absUrl, localName: localName));
    rewritten.add(localName);
  }

  return ParsedHlsMediaPlaylist(
    rewrittenPlaylist: rewritten.join('\n'),
    segments: segments,
    auxFiles: auxFiles,
  );
}
