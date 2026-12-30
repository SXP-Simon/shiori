import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'package:media_kit/media_kit.dart' as native show AudioTrack;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/hls_sections.dart';
import 'package:shiori/services/player/playback_gateway.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/player/cinema_controls.dart';
import 'package:shiori/ui/player/source_picker.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

class _Events extends PlatformPlayer {
  _Events() : super(configuration: const PlayerConfiguration());
  void playing(bool play) => playingController.add(play);
  void dimensions(int width, int height) {
    widthController.add(width);
    heightController.add(height);
  }

  void position(Duration pos) => positionController.add(pos);
  void duration(Duration value) => durationController.add(value);
  void subtitle(List<String> lines) => subtitleController.add(lines);
  void complete() {
    // Backends can reset completion and report the same end again after pause.
    completedController.add(false);
    completedController.add(true);
  }

  void error(String message) => errorController.add(message);
  void buffering(bool active) => bufferingController.add(active);
  void tracks(Tracks tracks) => tracksController.add(tracks);
}

class _Backend extends Fake implements NativePlayer {
  final _events = _Events();
  @override
  final configuration = const PlayerConfiguration();
  @override
  PlayerState state = PlayerState();
  @override
  PlayerStream get stream => _events.stream;
  @override
  bool disposed = false;

  final opened = <String>[];
  Completer<void>? opening;
  Completer<void>? stopping;
  int stops = 0;
  final requestHeaders = <Map<String, String>?>[];
  bool rejectProxy = false;
  bool video = true;
  bool startPlaying = true;
  final properties = <String, String>{};
  final seeks = <Duration>[];
  final starts = <Duration?>[];
  bool ignoreStart = false;
  bool omitSeekTick = false;
  Completer<void>? seekResult;
  Duration length = const Duration(seconds: 100);
  final subtitles = <SubtitleTrack>[];
  final audio = <native.AudioTrack>[];

  @override
  Future<void> dispose({bool synchronized = true}) => _events.dispose();

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    opened.add((playable as Media).uri);
    starts.add(playable.start);
    requestHeaders.add(playable.httpHeaders);
    if (opening != null) await opening!.future;
    state = state.copyWith(
      position: ignoreStart ? Duration.zero : playable.start ?? Duration.zero,
      duration: length,
      width: video ? 1280 : 0,
      height: video ? 720 : 0,
      playing: play && startPlaying,
      tracks: const Tracks(),
      track: const Track(),
      subtitle: const ['', ''],
      buffering: false,
      buffer: Duration.zero,
      completed: false,
    );
    _events.buffering(false);
    _events.playing(state.playing);
  }

  @override
  Future<void> stop({
    bool open = false,
    bool synchronized = true,
    bool notify = true,
  }) async {
    stops++;
    if (stopping case final pending?) await pending.future;
    state = state.copyWith(playing: false);
    _events.playing(false);
  }

  @override
  Future<void> playOrPause({bool notify = true, bool synchronized = true}) =>
      state.playing ? pause() : play();

  @override
  Future<void> play({bool synchronized = true}) async {
    state = state.copyWith(playing: true);
    _events.playing(true);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    await stop();
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {
    state = state.copyWith(rate: rate);
  }

  @override
  Future<void> setSubtitleTrack(
    SubtitleTrack track, {
    bool synchronized = true,
  }) async {
    subtitles.add(track);
    state = state.copyWith(track: state.track.copyWith(subtitle: track));
  }

  @override
  Future<void> setAudioTrack(
    native.AudioTrack track, {
    bool synchronized = true,
  }) async {
    audio.add(track);
    state = state.copyWith(track: state.track.copyWith(audio: track));
  }

  void deliver(Tracks tracks) {
    state = state.copyWith(tracks: tracks);
    _events.tracks(tracks);
  }

  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) async {
    seeks.add(duration);
    if (seekResult case final command?) await command.future;
    if (!omitSeekTick) tick(duration);
  }

  @override
  Future<void> setProperty(
    String name,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[name] = value;
  }

  @override
  Future<String> getProperty(
    String name, {
    bool waitForInitialization = true,
  }) async => rejectProxy && name == 'http-proxy' ? '' : properties[name] ?? '';

  void tick(Duration at) {
    state = state.copyWith(position: at);
    _events.position(at);
  }

  void cue(String text) {
    state = state.copyWith(subtitle: [text, '']);
    _events.subtitle(state.subtitle);
  }

  void buffer(bool active) {
    state = state.copyWith(buffering: active);
    _events.buffering(active);
  }

  void finish() {
    tick(state.duration);
    state = state.copyWith(completed: true);
    _events.complete();
  }

  // mpv's eof-reached flag is independent of time-pos. The player can
  // stop and signal completion without ever delivering the target clock.
  void finishWithoutPosition() {
    state = state.copyWith(playing: false, completed: true);
    _events.playing(false);
    _events.complete();
  }
}

class _Video extends Fake implements VideoController {
  _Video(this.player);
  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

// Expose a texture to media_kit's real Video widget. The test observes the
// attached render object, without requiring a decoder or native pixels.
class _VideoOutput extends PlatformVideoController {
  _VideoOutput(Player player)
    : super(player, const VideoControllerConfiguration()) {
    id.value = 7;
    rect.value = const Rect.fromLTWH(0, 0, 1280, 720);
  }

  @override
  Future<void> setSize({int? width, int? height}) =>
      throw UnsupportedError('Android output size follows the video');
}

class _Library extends SourceLibrary {
  var queries = 0;
  final requests = <(String?, List<String>)>[];
  final attempts = <String>[];
  final delays = <String, Completer<void>>{};
  final failures = <String, SourceIssue>{};
  bool sharedChannel = false;
  SourceIssue? refusedLookup;
  final searchFailures = <String, SourceIssue>{};
  final sides = <String, List<SubtitleItem>>{};
  final captions = <(String, String, CancelToken?)>[];
  Completer<void>? searching;
  Completer<String?>? delayedCaption;
  @override
  Future<String?> subtitle(
    String sourceId,
    String url, {
    CancelToken? cancelToken,
  }) async {
    captions.add((sourceId, url, cancelToken));
    final pending = delayedCaption;
    if (pending != null) return pending.future;
    return 'WEBVTT\n\n00:00.000 --> 00:01.000\nTest caption\n';
  }

  final enabled = {'A', 'B', 'C', 'D'};
  @override
  int revision = 0;
  @override
  int get enabledCount => enabled.length;
  @override
  bool isEnabled(String sourceId) => enabled.contains(sourceId);
  void disable(String id) {
    enabled.remove(id);
    revision++;
    notifyListeners();
  }

  @override
  Stream<SourceBatch> search(
    List<String> titles, {
    String? subjectKey,
    String? preferredSourceId,
    CancelToken? cancelToken,
  }) async* {
    queries++;
    requests.add((subjectKey, titles));
    if (searching case final gate?) await gate.future;
    var index = 0;
    for (final name in [...enabled]) {
      final issue = searchFailures[name];
      if (issue != null) {
        yield SourceBatch(
          sourceId: name,
          sourceName: name,
          priority: index++,
          failure: SourceFailure(issue),
        );
        continue;
      }
      yield SourceBatch(
        sourceId: name,
        sourceName: name,
        priority: index++,
        roads: [
          for (final line in [name, if (sharedChannel && name == 'A') 'Mirror'])
            SourceRoad(
              id: 'line-$line',
              sourceId: name,
              sourceName: name,
              title: titles.first,
              detailUrl: 'https://example.org/title',
              name: line == name ? 'Main' : line,
              episodes: {for (var i = 1; i <= 3; i++) i: 'page-$i'},
              priority: 0,
            ),
        ],
      );
    }
  }

  @override
  Future<HlsStreamSource> resolve(
    SourceRoad road,
    int episode, {
    CancelToken? cancelToken,
    bool hlsOnly = false,
  }) async {
    final line = road.id == 'line-Mirror' ? 'Mirror' : road.sourceId;
    final attempt = '$line$episode';
    attempts.add(attempt);
    if (attempt == 'A1' && refusedLookup != null) {
      throw EpisodeLookupRefused(refusedLookup!);
    }
    // Deliberately ignore cancellation, emulating a late callback.
    await delays[attempt]?.future;
    final issue = failures[attempt];
    if (issue != null) throw SourceFailure(issue);
    return HlsStreamSource(
      id: attempt,
      name: attempt,
      m3u8Url: 'https://media.example.org/$attempt.m3u8',
      headers: const {'Referer': 'https://example.org/'},
      subtitles: sides[attempt] ?? const [],
    );
  }
}

class _Resolver extends StreamResolver {
  List<String> origins = const [];
  bool subSources = false;
  Completer<WatchSession>? primary;
  final requests = <AudioTrack>[];
  final captions = <String>[];
  @override
  Future<String?> fetchSubtitleVtt(String url) async {
    captions.add(url);
    return null;
  }

  @override
  Future<WatchSession> resolveWatch(
    String watchUrl, {
    AudioTrack lang = AudioTrack.sub,
    String animeSlug = '',
  }) async {
    requests.add(lang);
    final episode = int.tryParse(watchUrl.split('/').last) ?? 1;
    if (primary case final pending?) {
      primary = null;
      return WatchSession(
        animeSlug: animeSlug,
        watchUrl: watchUrl,
        lang: lang,
        enTitle: 'Test series',
        jpTitle: 'テスト',
        episodeNumber: episode,
        episodeTitle: 'Test',
        embedUrls: const {'backup': 'https://megaplay.buzz/video'},
        pendingUpdate: pending.future,
      );
    }
    return WatchSession(
      animeSlug: animeSlug,
      watchUrl: watchUrl,
      enTitle: 'Test series',
      jpTitle: 'テスト',
      episodeNumber: episode,
      episodeTitle: 'Test',
      lang: lang,
      nativeSources: [
        if (lang == AudioTrack.sub && subSources)
          for (final id in [15, 16])
            HlsStreamSource(
              id: 's$id',
              name: 'Server $id',
              m3u8Url: 'https://media.example.org/sub-$id.m3u8',
            ),
        if (lang == AudioTrack.dub)
          HlsStreamSource(
            altOrigins: origins,
            id: 'native1',
            name: 'Native',
            m3u8Url: 'https://media.example.org/dub.m3u8',
          ),
      ],
    );
  }
}

class _Downloads extends HlsDownloadManager {
  _Downloads() : super(resolver: StreamResolver(), store: LocalShelfStore());
  int? cached;
  final batches = <(String, AudioTrack, List<String>)>[];

  @override
  Future<int> enqueueEpisodes({
    required String animeSlug,
    required String infoUrl,
    required String enTitle,
    required String jpTitle,
    List<String> sourceAliases = const [],
    required String posterUrl,
    String backdropUrl = '',
    required List<EpisodeItem> episodes,
    required AudioTrack audio,
  }) async {
    batches.add((animeSlug, audio, episodes.map((e) => e.watchUrl).toList()));
    return episodes.length;
  }

  @override
  DownloadTaskRecord? completedTaskFor({
    required String slug,
    required int episodeNumber,
    required AudioTrack audio,
    String? watchUrl,
  }) {
    if (episodeNumber != cached) return null;
    return DownloadTaskRecord(
      id: 'cached',
      animeSlug: slug,
      infoUrl: 'https://bgm.tv/subject/42',
      enTitle: 'Test series',
      jpTitle: 'テスト',
      posterUrl: '',
      episodeNumber: episodeNumber,
      episodeTitle: 'Test',
      watchUrl: watchUrl!,
      audio: audio,
      status: DownloadStatus.completed,
      localPlaylistPath: '/cache/playlist.m3u8',
      createdAtMs: 0,
      updatedAtMs: 0,
    );
  }
}

class _AniListTracking {
  final api = AniListFixture();
  final writes = <Map<String, dynamic>>[];
  int checks = 0;

  _AniListTracking({
    int episodes = 1,
    Future<Map<String, dynamic>>? firstCheck,
  }) {
    const entry = {
      'id': 101,
      'mediaId': 42,
      'userId': 11,
      'status': 'CURRENT',
      'progress': 0,
      'private': true,
    };
    api.respond = (query, variables) {
      if (query.contains('ProgressTarget')) {
        checks++;
        if (checks == 1 && firstCheck != null) return firstCheck;
      }
      if (query.contains('SaveMediaListEntry')) {
        writes.add(variables);
        return {
          'SaveMediaListEntry': {...entry, ...variables},
        };
      }
      return {
        'Viewer': {'id': 11, 'name': 'Test'},
        'Media': {
          'id': 42,
          'type': 'ANIME',
          'episodes': episodes,
          'title': {'english': 'Test series'},
          'mediaListEntry': entry,
        },
      };
    };
  }
}

class _Controller extends AppController {
  _Controller({
    required super.sources,
    required super.resolver,
    required super.downloads,
    super.store,
    super.anilist,
  });

  final synced = <(String, int, String)>[];
  bool bangumiMatched = true;
  @override
  Future<bool> markBangumiPlayed(
    String slug,
    int episodeNumber,
    String watchUrl,
  ) async {
    synced.add((slug, episodeNumber, watchUrl));
    return bangumiMatched;
  }
}

class _Theater {
  final local = _TheaterStore();
  final library = _Library();
  final timelines = <String, void Function(HlsTimeline)>{};
  final filters = <bool>[];
  final transports = <String, (CancelToken, GatewayFailure)>{};
  final backend = _Backend();
  late final video = _Video(Player(platformPlayer: backend));
  final resolver = _Resolver();
  final downloads = _Downloads();
  late final controller = _Controller(
    store: local,
    sources: library,
    resolver: resolver,
    downloads: downloads,
    anilist: aniList?.client,
  );
  _Theater(this.tester, {this.aniList});
  final AniListFixture? aniList;
  final WidgetTester tester;

  Future<void> show({
    double width = 390,
    double height = 850,
    double scale = 1.0,
    TargetPlatform platform = TargetPlatform.android,
    bool english = false,
    AudioTrack audio = AudioTrack.dub,
    Future<String?> Function()? sampleNetwork,
    AppLanguage language = AppLanguage.en,
    String? watchUrl,
    AnimeDetail? metadata,
    SkipSettings? skipSettings,
  }) async {
    SharedPreferences.setMockInitialValues({'shiori_autoplay_next_v1': true});
    await controller.store.init();
    if (skipSettings != null) {
      await controller.store.saveSkipSettings(skipSettings);
    }
    if (english) {
      await controller.setViewingMode(
        ViewingMode.english,
        tracker: aniList == null
            ? TrackingService.bangumi
            : TrackingService.aniList,
      );
    }
    if (aniList != null) {
      await tester.runAsync(() => controller.connectAniListWithToken('sample'));
      await controller.setAniListAutoSync(true);
    }
    addTearDown(controller.dispose);
    addTearDown(backend.dispose);
    addTearDown(video.notifier.dispose);
    await tester.binding.setSurfaceSize(Size(width, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = AnimeDetail(
      anilistId: aniList == null ? null : 42,
      slug: english ? 'test-en' : bangumiSlug(42),
      infoUrl: english
          ? 'https://9anime.ms/info/test-en'
          : 'https://bgm.tv/subject/42',
      enTitle: 'Test series',
      jpTitle: 'テスト',
      posterUrl: '',
      episodes: [
        for (var i = 1; i <= 3; i++)
          EpisodeItem(
            number: i,
            title: 'Episode $i',
            watchUrl: english
                ? 'https://9anime.ms/watch/test-en/$i'
                : bangumiWatchUrl(42, i == 3 ? 0 : 4200 + i, i),
            hasDub: english,
          ),
      ],
    );
    final detail = metadata ?? fixture;
    final start = tester.binding.clock.now();
    await tester.pumpWidget(
      MaterialApp(
        locale: language.locale,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        supportedLocales: AppLanguage.supportedLocales,
        theme: buildNouveauTheme(
          BotanicalPalette.celadon,
          Brightness.light,
        ).copyWith(platform: platform),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, height),
            textScaler: TextScaler.linear(scale),
          ),
          child: TheaterScreen.test(
            controller: controller,
            watchUrl: watchUrl ?? detail.episodes.first.watchUrl,
            animeDetail: detail,
            initialAudio: audio,
            video: video,
            gateway:
                (
                  source,
                  cancel,
                  failure, {
                  required filterAds,
                  required onTimeline,
                }) async {
                  timelines[source.id] = onTimeline;
                  filters.add(filterAds);
                  transports[source.id] = (cancel, failure);
                  return Uri.parse('http://127.0.0.1:12345/${source.id}.m3u8');
                },
            elapsed: () => tester.binding.clock.now().difference(start),
            sampleNetwork: sampleNetwork,
          ),
        ),
      ),
    );
    await drain();
  }

  Future<void> drain() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> tap(String label) async {
    final target = find.text(label).first;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await drain();
  }

  Future<void> showControls() async {
    if (find.byType(NouveauCinemaSkipButton).hitTestable().evaluate().isEmpty) {
      await tester.tapAt(tester.getCenter(find.byType(CinemaControls)));
      await drain();
    }
  }

  Future<void> nextEpisode() async {
    await showControls();
    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await drain();
  }

  Future<PlayerSourcePicker> sources() async {
    await tap('Playback source');
    return tester.widget<PlayerSourcePicker>(find.byType(PlayerSourcePicker));
  }

  Future<void> openDetails() async {
    await tap('Test series');
    final theater = find.byType(TheaterScreen, skipOffstage: false);
    expect(ModalRoute.of(tester.element(theater))!.isCurrent, isFalse);
  }

  Future<void> returnToTheater() async {
    final theater = find.byType(TheaterScreen, skipOffstage: false);
    Navigator.of(tester.element(theater)).pop();
    await drain();
    expect(find.byType(TheaterScreen), findsOneWidget);
  }

  Future<void> openMore() async {
    final controls = find.byType(CinemaControls).first;
    tester.widget<CinemaControls>(controls).onMore!(tester.element(controls));
    await drain();
  }

  Future<void> sleep(String setting) async {
    await openMore();
    await tap('Sleep timer');
    await tap(setting);
    await closeMore();
  }

  Future<void> closeMore() async {
    final close = find.byTooltip('Close').last;
    await tester.ensureVisible(close);
    await tester.pump();
    await tester.tap(close.hitTestable());
    await drain();
  }

  Future<(TestGesture, Duration)> beginSwipe({bool backward = false}) async {
    final prior = backend.seeks.toList();
    final surface = tester.getRect(find.byType(CinemaControls).first);
    final finger = await tester.startGesture(surface.center);
    final step = surface.width / 12 * (backward ? -1 : 1);
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(Offset(step, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(backend.seeks, prior);
    final hud = tester.widget<NouveauCinemaSeekHud>(
      find.byType(NouveauCinemaSeekHud),
    );
    expect(hud.cancelling, isFalse);
    return (finger, hud.position);
  }

  Future<void> releaseSwipe(TestGesture finger) async {
    await finger.up();
    await tester.pump();
    // Let any seek feedback and control bars time out.
    await tester.pump(const Duration(seconds: 3));
  }

  Future<void> confirm() async {
    final start = backend.state.position;
    for (var i = 0; i <= 11; i++) {
      backend.tick(start + Duration(milliseconds: 500 * i));
      await tester.pump(const Duration(milliseconds: 500));
    }
  }
}

class _TheaterStore extends LocalShelfStore {
  bool refuseWrites = false;
  int attempts = 0;

  @override
  Future<void> saveProgressMap(Map<String, WatchProgress> map) async {
    attempts++;
    if (refuseWrites) throw StateError('disk full');
    await super.saveProgressMap(map);
  }

  @override
  Future<bool> saveAutoPip(bool value) async {
    if (refuseWrites) return false;
    return super.saveAutoPip(value);
  }
}

class _CinemaBridge {
  _CinemaBridge(this.tester, {bool supported = true}) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'supported':
          return supported;
        case 'playback':
          updates.add(Map<String, dynamic>.from(call.arguments as Map));
          return true;
        case 'enter':
          enters++;
          return false;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  final WidgetTester tester;
  static const _channel = MethodChannel('io.shiori.nouveau.shiori/cinema');
  final updates = <Map<String, dynamic>>[];
  int enters = 0;
  bool get armed => updates.last['autoEnter'] as bool;
  bool get playing => updates.last['playing'] as bool;

  Future<void> send(String method, [Object? args]) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
    await tester.pump();
  }
}

void main() {
  group('playback sections', () {
    void chapters(_Backend backend) {
      backend.length = const Duration(seconds: 1470);
      backend.properties.addAll({
        'chapters': '4',
        'chapter-list/0/title': 'Cold open',
        'chapter-list/0/time': '0',
        'chapter-list/1/title': 'OP',
        'chapter-list/1/time': '8',
        'chapter-list/2/title': 'Episode',
        'chapter-list/2/time': '98.75',
        'chapter-list/3/title': 'ED',
        'chapter-list/3/time': '1380',
      });
    }

    const automatic = SkipSettings(songs: SkipMode.automatic);

    Future<void> play(_Theater app, int from, int through) async {
      for (int i = from * 2; i <= through * 2; i++) {
        app.backend.tick(Duration(milliseconds: i * 500));
        await app.tester.pump(const Duration(milliseconds: 500));
      }
    }

    testWidgets(
      'default offer is small, then leaves the screen until controls reopen',
      (tester) async {
        final app = _Theater(tester);
        chapters(app.backend);
        await app.show(width: 320, scale: 1.7);
        await play(app, 0, 8);
        final video = tester.getRect(find.byType(CinemaControls));
        final hint = find.text('Skip intro');
        expect(hint.hitTestable(), findsOneWidget);
        expect(tester.getRect(hint).left, lessThan(video.center.dx));
        expect(tester.getRect(hint).top, greaterThan(video.center.dy));
        expect(find.byType(CinemaTransport), findsNothing);
        await play(app, 9, 15);
        expect(hint, findsNothing);
        await app.showControls();
        expect(hint.hitTestable(), findsOneWidget);
        expect(tester.getRect(hint).left, lessThan(video.center.dx));
        expect(
          tester.getRect(hint).bottom,
          lessThanOrEqualTo(
            tester.getRect(find.byType(NouveauCinemaSeekBar)).top,
          ),
        );
        expect(
          tester.getRect(hint).bottom,
          lessThan(
            tester.getRect(find.byType(NouveauCinemaPlayPauseButton)).top,
          ),
        );
        await tester.tap(hint);
        await app.drain();
        expect(app.backend.seeks, [const Duration(milliseconds: 98750)]);
        expect(find.text('Skipped intro'), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await app.drain();
        expect(app.backend.seeks.last, const Duration(seconds: 15));
        expect(hint, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a cancellable automatic OP, a terminal ED and normal autoplay',
      (tester) async {
        final app = _Theater(tester);
        chapters(app.backend);
        await app.show(skipSettings: automatic);
        await play(app, 0, 4);
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await play(app, 5, 12);
        expect(app.backend.seeks, isEmpty);
        await play(app, 1374, 1380);
        expect(app.backend.seeks, [app.backend.length]);
        app.backend.finish();
        await app.drain();
        expect(app.library.attempts, ['A1', 'A2']);
        expect(find.text('Undo'), findsNothing);
      },
    );

    for (final control in ['Skip ending', '85', 'ArrowRight']) {
      testWidgets('paused $control stays on this episode until replay', (
        tester,
      ) async {
        final app = _Theater(tester);
        chapters(app.backend);
        final end = app.backend.length;
        await app.show();
        await play(app, 1374, 1380);
        await app.backend.pause();
        if (control != 'Skip ending') {
          app.backend.tick(end - const Duration(seconds: 2));
        }
        await app.drain();
        if (control == 'ArrowRight') {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        } else {
          await app.showControls();
          await tester.tap(find.text(control).hitTestable());
        }
        await app.drain();
        if (app.backend.seeks.single == end) app.backend.finish();
        await app.drain();
        expect(app.library.attempts, ['A1']);
        expect(app.backend.state.playing, isFalse);
        expect(
          app.backend.seeks.single,
          end - const Duration(milliseconds: 100),
        );

        await app.backend.play();
        await app.drain();
        app.backend.finish();
        await app.drain();
        expect(app.library.attempts, ['A1', 'A2']);
      });
    }

    for (final desktop in [false, true]) {
      final platform = desktop
          ? TargetPlatform.windows
          : TargetPlatform.android;
      final pointer = desktop
          ? PointerDeviceKind.mouse
          : PointerDeviceKind.touch;
      testWidgets(
        'paused timeline release stays on the current episode ($platform)',
        (tester) async {
          final app = _Theater(tester);
          await app.show(platform: platform, width: desktop ? 1100 : 390);
          await app.confirm();
          await app.backend.pause();
          await app.showControls();
          final bar = find.byType(NouveauCinemaSeekBar);
          expect(tester.widget<NouveauCinemaSeekBar>(bar).desktop, desktop);
          final rect = tester.getRect(bar);
          final finger = await tester.startGesture(rect.center, kind: pointer);
          await finger.moveTo(rect.centerRight + const Offset(36, 0));
          await tester.pump(const Duration(seconds: 4));
          expect(app.backend.seeks, isEmpty);
          await finger.up();
          await app.drain();
          final end = app.backend.length;
          if (app.backend.seeks.single == end) app.backend.finish();
          await app.drain();
          expect(
            app.backend.seeks.single,
            end - const Duration(milliseconds: 100),
          );
          expect(app.backend.state.playing, isFalse);
          expect(app.library.attempts, ['A1']);
          expect(
            tester.widget<NouveauCinemaSeekBar>(bar).position,
            app.backend.seeks.single,
          );

          await app.backend.play();
          await app.drain();
          await tester.tapAt(
            rect.centerRight - const Offset(2, 0),
            kind: pointer,
          );
          await app.drain();
          expect(app.backend.seeks.last, end);
          app.backend.finish();
          await app.drain();
          expect(app.library.attempts, ['A1', 'A2']);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'a playing timeline seek to EOF waits for completion without a final position',
      (tester) async {
        final app = _Theater(tester);
        app.backend.omitSeekTick = true;
        await app.show();
        await app.confirm();
        await app.showControls();
        final bar = tester.getRect(find.byType(NouveauCinemaSeekBar));
        await tester.dragFrom(bar.center, Offset(bar.width, 0));
        await app.drain();
        expect(app.backend.seeks, [app.backend.length]);
        expect(app.library.attempts, ['A1']);
        expect(
          app.backend.state.position,
          lessThan(app.backend.length - const Duration(seconds: 2)),
        );
        app.backend.finishWithoutPosition();
        await app.drain();
        expect(app.library.attempts, ['A1', 'A2']);
      },
    );

    testWidgets('quick forward to EOF honors sleep without a final position', (
      tester,
    ) async {
      final app = _Theater(tester);
      app.backend.omitSeekTick = true;
      await app.show();
      await app.confirm();
      await app.sleep('After ep');
      app.backend.tick(const Duration(seconds: 25));
      await app.drain();
      await app.showControls();
      await tester.tap(find.text('85').hitTestable());
      await app.drain();
      expect(app.backend.seeks, [app.backend.length]);
      expect(app.backend.state.playing, isTrue);
      final stops = app.backend.stops;
      app.backend.finishWithoutPosition();
      await app.drain();
      expect(app.backend.stops, stops + 1);
      expect(app.library.attempts, ['A1']);
    });

    testWidgets('a timeline drag cannot seek a replacement episode', (
      tester,
    ) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      await app.showControls();
      final rect = tester.getRect(find.byType(NouveauCinemaSeekBar));
      final finger = await tester.startGesture(rect.center);
      await finger.moveTo(rect.centerRight);
      await tester.pump();
      tester.widget<CinemaControls>(find.byType(CinemaControls)).onNext!();
      await app.drain();
      await finger.up();
      await app.drain();
      expect(app.library.attempts, ['A1', 'A2']);
      expect(app.backend.seeks, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a paused timeline never advances on a rounded EOF until resumed',
      (tester) async {
        final app = _Theater(tester);
        await app.show();
        await app.confirm();
        await app.backend.pause();
        await app.drain();
        tester
            .widget<CinemaControls>(find.byType(CinemaControls))
            .seekTo(app.backend.length);
        await app.drain();
        expect(
          app.backend.seeks.single,
          app.backend.length - const Duration(milliseconds: 100),
        );
        app.backend.finishWithoutPosition();
        await app.drain();
        expect(app.library.attempts, ['A1']);
        await app.backend.play();
        await app.drain();
        app.backend.finish();
        await app.drain();
        expect(app.library.attempts, ['A1', 'A2']);
      },
    );

    testWidgets('holding a timeline preview across the OP does not auto-skip', (
      tester,
    ) async {
      final app = _Theater(tester);
      chapters(app.backend);
      await app.show(skipSettings: automatic);
      await app.showControls();
      final bar = tester.getRect(find.byType(NouveauCinemaSeekBar));
      final finger = await tester.startGesture(bar.center);
      await finger.moveBy(const Offset(50, 0));
      await play(app, 0, 10);
      expect(app.backend.seeks, isEmpty);
      await finger.cancel();
      await app.drain();
      await play(app, 11, 18);
      expect(app.backend.seeks, isEmpty);
      await play(app, 1374, 1381);
      expect(app.backend.seeks, [app.backend.length]);
    });

    for (final userPause in [false, true]) {
      testWidgets(
        'terminal seek distinguishes a pause property from a pause command (user: $userPause)',
        (tester) async {
          final app = _Theater(tester);
          app.backend.omitSeekTick = true;
          await app.show();
          await app.confirm();
          await app.showControls();
          tester
              .widget<CinemaControls>(find.byType(CinemaControls))
              .seekTo(app.backend.length);
          await tester.pump();
          if (userPause) {
            await tester.tap(find.byType(NouveauCinemaPlayPauseButton));
          } else {
            // The pause property can change before eof-reached in mpv.
            app.backend.state = app.backend.state.copyWith(playing: false);
            app.backend._events.playing(false);
          }
          await tester.pump();
          expect(app.backend.state.playing, isFalse);
          app.backend.finishWithoutPosition();
          await app.drain();
          expect(app.library.attempts, ['A1', if (!userPause) 'A2']);
        },
      );
    }

    for (final result in ['accepted', 'rejected']) {
      testWidgets('early EOF waits for the terminal seek result ($result)', (
        tester,
      ) async {
        final app = _Theater(tester);
        app.backend.omitSeekTick = true;
        await app.show();
        await app.confirm();
        final command = app.backend.seekResult = Completer<void>();
        tester
            .widget<CinemaControls>(find.byType(CinemaControls))
            .seekTo(app.backend.length);
        await tester.pump();
        app.backend.finishWithoutPosition();
        await app.drain();
        expect(app.library.attempts, ['A1']);
        if (result == 'rejected') {
          command.completeError(StateError('seek failed'));
        } else {
          command.complete();
        }
        await app.drain();
        expect(app.library.attempts, ['A1', if (result == 'accepted') 'A2']);
        expect(tester.takeException(), isNull);
      });
    }

    for (final interruption in [
      'rewind',
      'near-end seek',
      'replacement',
      'truncated clock',
      'late completion',
      'changed duration',
    ]) {
      testWidgets(
        'an exact end seek cannot promote a stale EOF after $interruption',
        (tester) async {
          final app = _Theater(tester);
          app.backend.omitSeekTick = true;
          await app.show();
          await app.confirm();
          final controls = tester.widget<CinemaControls>(
            find.byType(CinemaControls),
          );
          controls.seekTo(app.backend.length);
          await tester.pump();
          expect(app.backend.seeks, [app.backend.length]);
          switch (interruption) {
            case 'rewind':
              controls.seekTo(const Duration(seconds: 3));
            case 'near-end seek':
              controls.seekTo(
                app.backend.length - const Duration(milliseconds: 1),
              );
            case 'replacement':
              (await app.sources()).items[1].onPlay!();
              await app.drain();
              await app.confirm();
            case 'truncated clock':
              app.backend.tick(const Duration(seconds: 18));
            case 'late completion':
              await tester.pump(const Duration(seconds: 3));
            case 'changed duration':
              app.backend._events.duration(const Duration(seconds: 108));
          }
          await tester.pump();
          app.backend.finishWithoutPosition();
          await app.drain();
          expect(app.library.attempts, [
            'A1',
            if (interruption == 'replacement') 'B1',
          ]);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'a paused forward action never rewinds a clip shorter than 100ms',
      (tester) async {
        final app = _Theater(tester);
        app.backend.length = const Duration(milliseconds: 80);
        await app.show();
        await app.backend.pause();
        app.backend.tick(const Duration(milliseconds: 40));
        await app.drain();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await app.drain();
        expect(app.backend.seeks, isEmpty);
        expect(app.backend.state.playing, isFalse);
      },
    );

    testWidgets(
      'terminal ED waits for EOF and respects sleep even without a final position',
      (tester) async {
        final app = _Theater(tester);
        chapters(app.backend);
        app.backend.omitSeekTick = true;
        await app.show(skipSettings: automatic);
        await app.sleep('After ep');
        await play(app, 1372, 1380);
        expect(app.backend.seeks, [app.backend.length]);
        expect(app.backend.state.playing, isTrue);
        expect(app.library.attempts, ['A1']);
        app.backend._events.complete();
        await app.drain();
        expect(app.backend.state.playing, isFalse);
        expect(app.library.attempts, ['A1']);
      },
    );

    void shortEpisode(_Backend backend, int ending) {
      chapters(backend);
      backend.length = const Duration(seconds: 360);
      backend.properties['chapter-list/3/time'] = '$ending';
    }

    for (final start in [270, 287, 288]) {
      for (final finalClock in [true, false]) {
        testWidgets(
          'terminal ED at $start of 360 uses the pre-skip position for tracking '
          '(final clock $finalClock)',
          (tester) async {
            final app = _Theater(tester);
            shortEpisode(app.backend, start);
            app.backend.omitSeekTick = !finalClock;
            await app.show(skipSettings: automatic);
            await play(app, start - 11, start);
            expect(app.backend.seeks, [app.backend.length]);
            if (finalClock) {
              app.backend.finish();
            } else {
              app.backend.finishWithoutPosition();
            }
            await app.drain();
            expect(app.library.attempts, ['A1', 'A2']);
            expect(app.controller.synced, hasLength(start >= 288 ? 1 : 0));
          },
        );
      }
    }

    testWidgets(
      'hiding a manual ED skip before its final clock cannot mark it watched',
      (tester) async {
        final app = _Theater(tester);
        shortEpisode(app.backend, 270);
        app.backend.omitSeekTick = true;
        await app.show();
        await play(app, 261, 272);
        await app.showControls();
        await tester.tap(find.text('Skip ending').hitTestable());
        expect(app.backend.seeks, [app.backend.length]);
        await app.openMore();
        app.backend.tick(const Duration(seconds: 272));
        await tester.pump();
        await app.closeMore();
        app.backend.finish();
        await app.drain();
        expect(app.controller.synced, isEmpty);
        expect(app.library.attempts, ['A1', 'A2']);
      },
    );

    testWidgets('AniList waits for 80% after undoing a terminal ED skip', (
      tester,
    ) async {
      mockCredentials();
      final tracking = _AniListTracking();
      final app = _Theater(tester, aniList: tracking.api);
      shortEpisode(app.backend, 270);
      await app.show(english: true);
      await play(app, 261, 272);
      await app.showControls();
      await tester.tap(find.text('Skip ending').hitTestable());
      await app.drain();
      expect(app.backend.seeks, [app.backend.length]);
      expect(tracking.checks, 0);
      await tester.tap(find.text('Undo').hitTestable());
      await app.drain();
      expect(app.backend.seeks.last, const Duration(seconds: 272));
      await play(app, 273, 287);
      expect(tracking.checks, 0);
      await play(app, 288, 289);
      expect(tracking.writes.single['progress'], 1);
    });

    testWidgets(
      'delayed chapter metadata is read once more after playback starts',
      (tester) async {
        final app = _Theater(tester);
        app.backend.length = const Duration(seconds: 1470);
        await app.show(skipSettings: automatic);
        chapters(app.backend);
        await play(app, 0, 13);
        expect(app.backend.seeks, [const Duration(milliseconds: 98750)]);
      },
    );

    testWidgets(
      'auto skip lands on a fractional boundary and the keyboard undoes once',
      (tester) async {
        final app = _Theater(tester);
        chapters(app.backend);
        await app.show(skipSettings: automatic);
        await play(app, 0, 8);
        expect(app.backend.seeks, [const Duration(milliseconds: 98750)]);
        expect(find.text('Undo').hitTestable(), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
        await app.drain();
        expect(app.backend.seeks.last, const Duration(seconds: 8));
        await play(app, 9, 16);
        expect(app.backend.seeks, hasLength(2));
        expect(find.text('Cancel'), findsNothing);
        expect(find.text('Undo'), findsNothing);
      },
    );

    testWidgets('a menu over the player prevents automatic seeking', (
      tester,
    ) async {
      final app = _Theater(tester);
      chapters(app.backend);
      await app.show(skipSettings: automatic);
      await play(app, 0, 5);
      await app.openMore();
      await play(app, 6, 10);
      await tester.tap(find.byTooltip('Close').last);
      await app.drain();
      await play(app, 11, 18);
      expect(app.backend.seeks, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a filtered ad receives one passive hint, stale timelines cannot change a new episode',
      (tester) async {
        final app = _Theater(tester);
        app.backend.length = const Duration(minutes: 20);
        await app.show(skipSettings: automatic);
        final old = app.timelines['A1']!;
        old((
          duration: app.backend.length,
          sections: [],
          cuts: [const Duration(seconds: 3)],
        ));
        await play(app, 0, 3);
        expect(find.text('Ad filtered'), findsOneWidget);
        expect(app.backend.seeks, isEmpty);
        await play(app, 4, 6);
        expect(find.text('Ad filtered'), findsNothing);
        await app.nextEpisode();
        old((
          duration: app.backend.length,
          sections: [],
          cuts: [const Duration(seconds: 3)],
        ));
        await play(app, 0, 3);
        expect(find.text('Ad filtered'), findsNothing);
        expect(app.backend.seeks, isEmpty);
      },
    );

    testWidgets(
      'long press edits quick forward, persists one OP/ED mode and disables filtering',
      (tester) async {
        final app = _Theater(tester);
        app.backend.length = const Duration(minutes: 24);
        await app.show();
        await app.showControls();
        await tester.longPress(find.text('85'));
        await app.drain();
        expect(find.text('Skip settings'), findsOneWidget);
        await app.tap('Auto-skip');
        expect(
          find.text('Automatic intro and ending skips enabled'),
          findsOneWidget,
        );
        await app.tap('Filter HLS ads');
        expect(
          find.text('HLS ad filtering stops with the next stream'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.byTooltip('One second more'));
        await tester.pump();
        await tester.tap(find.byTooltip('One second more'));
        await app.drain();
        expect(app.controller.store.loadSkipSettings().forwardSeconds, 86);
        expect(
          app.controller.store.loadSkipSettings().songs,
          SkipMode.automatic,
        );
        expect(app.controller.store.loadSkipSettings().filterAds, isFalse);
        await tester.ensureVisible(find.byTooltip('Close').last);
        await tester.pump();
        await tester.tap(find.byTooltip('Close').last);
        await app.drain();
        await app.showControls();
        expect(find.text('86').hitTestable(), findsOneWidget);
        await tester.tap(find.text('86'));
        await app.drain();
        expect(app.backend.seeks, [const Duration(seconds: 86)]);
        expect(find.text('Forward 86s'), findsOneWidget);
        await app.nextEpisode();
        expect(app.filters, [true, false]);
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets(
    'Home keeps one playing stream in PiP and interruption pauses it',
    (tester) async {
      final bridge = _CinemaBridge(tester);
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      expect(bridge.armed, isTrue);
      expect(bridge.updates.last['aspect'], closeTo(16 / 9, .001));
      final before = app.backend.state.position;
      final stops = app.backend.stops;
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      await bridge.send('mode', true);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      await tester.pump();
      expect(app.backend.stops, stops);
      expect(app.backend.state.playing, isTrue);
      expect(app.backend.state.position, before);
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isTrue);
      await bridge.send('control', 'forward');
      expect(app.backend.seeks.last, before + const Duration(seconds: 10));
      await bridge.send('control', 'pause');
      expect(app.backend.state.playing, isFalse);
      await bridge.send('control', 'play');
      expect(bridge.playing, isTrue);
      await bridge.send('interrupt');
      expect(app.backend.state.playing, isFalse);
      expect(bridge.playing, isFalse);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.inactive);
      await bridge.send('mode', false);
      lifecycle(AppLifecycleState.resumed);
      await app.drain();
      expect(app.backend.state.playing, isFalse);
      expect(bridge.armed, isFalse);
      await bridge.send('control', 'play');
      expect(app.backend.state.playing, isFalse);
      final center = tester.getCenter(find.byType(CinemaControls));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(center);
      await app.drain();
      expect(app.backend.state.playing, isTrue);
      expect(bridge.armed, isTrue);
      expect(app.backend.opened, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isFalse);
    },
  );

  testWidgets(
    'PiP retains the video and caption through focus loss until explicit play',
    (tester) async {
      final bridge = _CinemaBridge(tester);
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      final output = _VideoOutput(app.video.player);
      addTearDown(output.dispose);
      app.video.notifier.value = output;
      app.backend._events.dimensions(1280, 720);
      app.backend.cue('Evening breeze');
      await app.drain();
      await app.showControls();
      final video = find.byType(Video, skipOffstage: false);
      final texture = find.byType(Texture, skipOffstage: false);
      final play = find.byType(NouveauCinemaPlayPauseButton).hitTestable();
      final state = tester.state<VideoState>(video);
      final surface = tester.renderObject(texture);
      final position = app.backend.state.position;
      const pipSize = Size(192, 108);
      expect(play, findsOneWidget);

      void checkStage({required bool pip}) {
        expect(tester.state<VideoState>(video), same(state));
        expect(tester.renderObject(texture), same(surface));
        expect(surface.attached, isTrue);
        expect(tester.widget<Texture>(texture).textureId, output.id.value);
        expect(
          find.byType(CinemaControls, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          tester
              .widget<NouveauCinemaCaption>(find.byType(NouveauCinemaCaption))
              .pip,
          pip,
        );
        final cue = find.text('Evening breeze');
        expect(tester.getRect(video).contains(tester.getCenter(cue)), isTrue);
        expect(app.backend.opened, hasLength(1));
        expect(app.backend.seeks, isEmpty);
        expect(app.backend.state.position, position);
        if (!pip) return;
        expect(tester.getSize(video), pipSize);
        for (final hidden in [
          NouveauTheaterWorkbench,
          NouveauCinemaTopBar,
          CinemaTransport,
          NouveauCinemaSeekBar,
        ]) {
          expect(find.byType(hidden, skipOffstage: false), findsNothing);
        }
      }

      checkStage(pip: false);
      // A visible Android PiP activity is paused (Flutter inactive), not
      // stopped. Only the player itself pauses when audio focus is lost.
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      await bridge.send('mode', true);
      await tester.binding.setSurfaceSize(pipSize);
      await app.drain();
      expect(app.backend.state.playing, isTrue);
      checkStage(pip: true);
      await bridge.send('interrupt');
      await tester.pump(const Duration(seconds: 5));
      expect(app.backend.state.playing, isFalse);
      expect(bridge.playing, isFalse);
      checkStage(pip: true);

      await tester.binding.setSurfaceSize(const Size(390, 850));
      await bridge.send('mode', false);
      lifecycle(AppLifecycleState.resumed);
      await app.drain();
      checkStage(pip: false);
      await app.showControls();
      expect(
        tester.widget<NouveauCinemaPlayPauseButton>(play).playing,
        isFalse,
      );
      await tester.tap(play);
      await app.drain();
      expect(bridge.armed, isTrue);
      expect(app.backend.state.playing, isTrue);
      checkStage(pip: false);
      app.backend.cue('');
      await app.drain();
      expect(
        find.byType(NouveauCinemaCaption, skipOffstage: false),
        findsNothing,
      );
    },
  );

  testWidgets(
    'automatic PiP waits for video dimensions and disarms on a source change',
    (tester) async {
      final bridge = _CinemaBridge(tester);
      final app = _Theater(tester);
      app.backend.video = false;
      await app.show();
      expect(bridge.playing, isTrue);
      expect(bridge.armed, isFalse);
      app.backend.state = app.backend.state.copyWith(width: 1280, height: 720);
      app.backend._events.dimensions(1280, 720);
      await tester.pump();
      expect(bridge.armed, isTrue);
      final gate = app.library.delays['A2'] = Completer<void>();
      await app.nextEpisode();
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isFalse);
      app.backend.video = true;
      gate.complete();
      await app.drain();
      expect(bridge.armed, isTrue);
    },
  );

  testWidgets(
    'PiP follows playback and the current video route, including fullscreen',
    (tester) async {
      final bridge = _CinemaBridge(tester);
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      await app.backend.pause();
      await tester.pump();
      expect(bridge.armed, isFalse);
      await app.backend.play();
      await tester.pump();
      expect(bridge.armed, isTrue);
      const videoChannel = MethodChannel('com.alexmercerind/media_kit_video');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(videoChannel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(videoChannel, null));
      await enterFullscreen(tester.element(find.byType(CinemaControls)));
      await app.drain();
      expect(bridge.armed, isTrue);
      await app.openMore();
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isTrue);
      await tester.tap(find.byTooltip('Close').last);
      await app.drain();
      expect(bridge.armed, isTrue);
      await exitFullscreen(tester.element(find.byType(CinemaControls)));
      await app.drain();
      expect(bridge.armed, isTrue);
      await app.openDetails();
      await tester.pump(const Duration(seconds: 32));
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isFalse);
    },
  );

  testWidgets(
    'failed periodic checkpoints warn once and retry without pausing',
    (tester) async {
      const warning = 'Could not save progress. Will retry automatically.';
      final app = _Theater(tester);
      await app.show();
      app.local.refuseWrites = true;
      await app.confirm();
      expect(find.text(warning), findsOneWidget);
      final attempts = app.local.attempts;
      await app.confirm();
      expect(app.local.attempts, greaterThan(attempts));
      expect(find.text(warning), findsNothing);
      expect(app.backend.state.playing, isTrue);
      app.local.refuseWrites = false;
      await app.confirm();
      expect(
        app.local.loadProgressMap().values.single.positionSeconds,
        greaterThan(0),
      );
      app.local.refuseWrites = true;
      app.backend.tick(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 2));
      await app.drain();
      expect(find.text(warning), findsOneWidget);
    },
  );

  testWidgets(
    'feedback describes saved settings and a session-only PiP switch',
    (tester) async {
      final bridge = _CinemaBridge(tester);
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      expect(bridge.armed, isTrue);
      await app.openMore();
      await app.tap('Autoplay next');
      expect(find.text('Autoplay disabled'), findsOneWidget);
      await app.tap('Remember speed');
      expect(find.text('Playback speed memory disabled'), findsOneWidget);
      expect(app.local.loadRememberPlaybackRate(), isFalse);
      app.local.refuseWrites = true;
      await app.tap('Automatic picture-in-picture');
      expect(bridge.armed, isFalse);
      expect(
        find.text('PiP setting applies to this session only.'),
        findsOneWidget,
      );
      expect(app.local.loadAutoPip(), isTrue);
      expect(find.text('Automatic picture-in-picture disabled'), findsNothing);
    },
  );

  for (final (playing, waitInMenu) in [
    (true, false),
    (true, true),
    (false, false),
  ]) {
    testWidgets(
      'inline capture preview restores playing=$playing after the toolbar '
      'hides in the ${waitInMenu ? 'menu' : 'dialog'}',
      (tester) async {
        final bridge = _CinemaBridge(tester);
        final app = _Theater(tester);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await app.show();
        await app.confirm();
        if (!playing) await app.backend.pause();
        await app.showControls();
        // Tap the toolbar itself. Calling onMore with the theater's context
        // would miss disposal of the button while the overlay stays open.
        await tester.tap(find.byType(NouveauCinemaMoreButton).hitTestable());
        await app.drain();
        if (waitInMenu) {
          await tester.pump(const Duration(seconds: 6));
          await app.drain();
        }
        await tester.tap(find.byTooltip('Take screenshot').hitTestable());
        await app.drain();
        expect(find.byType(NouveauCinemaFrameDialog), findsOneWidget);
        expect(app.backend.state.playing, isFalse);
        expect(bridge.armed, isFalse);
        if (!waitInMenu) {
          await tester.pump(const Duration(seconds: 6));
          await app.drain();
        }
        await tester.tap(find.byTooltip('Close').hitTestable());
        await app.drain();
        expect(find.byType(NouveauCinemaFrameDialog), findsNothing);
        expect(app.backend.state.playing, playing);
        expect(bridge.playing, playing);
      },
    );
  }

  testWidgets(
    'inline tools and opt-out remain reachable, manual PiP denial falls back to pause',
    (tester) async {
      final bridge = _CinemaBridge(tester);
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      await app.showControls();
      expect(find.byTooltip('Skip 85 seconds').hitTestable(), findsOneWidget);
      await app.openMore();
      expect(find.byTooltip('Take screenshot').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Lock screen').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Skip 85 seconds').hitTestable(), findsNothing);
      await app.tap('Automatic picture-in-picture');
      expect(
        find.text('Automatic picture-in-picture disabled'),
        findsOneWidget,
      );
      await app.closeMore();
      final reopened = LocalShelfStore();
      await reopened.init();
      expect(reopened.loadAutoPip(), isFalse);
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isTrue);
      final controls = find.byType(CinemaControls);
      tester.widget<CinemaControls>(controls).float(tester.element(controls));
      await app.drain();
      expect(bridge.enters, 1);
      expect(app.backend.state.playing, isTrue);
      await app.openMore();
      await tester.tap(find.byTooltip('Lock screen'));
      await app.drain();
      expect(find.byTooltip('Unlock screen').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Unlock screen'));
      await app.drain();
      expect(find.byType(CinemaTransport), findsOneWidget);
      expect(find.byIcon(Icons.lock_open_rounded), findsNothing);
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      await tester.pump();
      expect(app.backend.state.playing, isFalse);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await app.drain();
      expect(app.backend.state.playing, isFalse);
    },
  );

  testWidgets(
    'audio-only hosts cannot reacquire focus from a late video size',
    (tester) async {
      final bridge = _CinemaBridge(tester, supported: false);
      var interruptions = 0;
      final window = CinemaWindow(
        control: (_) => fail('An audio-only host has no video controls'),
        onInterrupt: () => interruptions++,
      );
      addTearDown(window.dispose);
      await window.initialize();
      window.sync(playing: true, autoEnter: true, chinese: false);
      await bridge.send('interrupt');
      expect(interruptions, 1);

      // The decoder and locale can update before the pause is acknowledged.
      void sync(bool playing) => window.sync(
        playing: playing,
        autoEnter: true,
        chinese: true,
        aspect: 16 / 9,
      );
      sync(true);
      sync(false);
      await bridge.send('interrupt');
      expect(interruptions, 1);
      sync(true);
      await tester.pump();
      expect(bridge.updates.map((update) => update['playing']), [
        true,
        false,
        true,
      ]);
      expect(bridge.armed, isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'audio interruptions work without PiP and never restart a paused player',
    (tester) async {
      final bridge = _CinemaBridge(tester, supported: false);
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      expect(bridge.armed, isFalse);
      expect(bridge.playing, isTrue);
      await bridge.send('interrupt');
      await bridge.send('interrupt');
      expect(app.backend.state.playing, isFalse);
      expect(bridge.playing, isFalse);
      await app.drain();
      expect(app.backend.opened, hasLength(1));
    },
  );

  for (final english in [true, false]) {
    testWidgets(
      'theater keeps the playing ${english ? "DUB" : "mainland"} episode selected until download confirmation',
      (tester) async {
        final app = _Theater(tester);
        await app.show(english: english, audio: AudioTrack.dub);
        if (!english) await app.nextEpisode();
        final opened = app.backend.opened.toList();
        await app.tap('Download');
        expect(app.downloads.batches, isEmpty);
        expect(find.text('DUB'), english ? findsWidgets : findsNothing);
        expect(
          find.text('Now playing · Episode ${english ? 1 : 2}'),
          findsOneWidget,
        );
        await app.tap('Download 1 episode');
        final (slug, audio, urls) = app.downloads.batches.single;
        expect(slug, english ? 'test-en' : bangumiSlug(42));
        expect(audio, english ? AudioTrack.dub : AudioTrack.sub);
        expect(urls, [
          english
              ? 'https://9anime.ms/watch/test-en/1'
              : bangumiWatchUrl(42, 4202, 2),
        ]);
        expect(app.backend.opened, opened);
        expect(find.text('Queued 1 episode.'), findsOneWidget);
      },
    );
  }

  WatchSession latePrimary({AudioTrack audio = AudioTrack.sub}) => WatchSession(
    animeSlug: 'test-en',
    watchUrl: 'https://9anime.ms/watch/test-en/1',
    lang: audio,
    enTitle: 'Test series',
    jpTitle: 'テスト',
    episodeNumber: 1,
    episodeTitle: 'Test',
    nativeSources: const [
      HlsStreamSource(
        id: 's15',
        name: 'Server 15',
        m3u8Url: 'https://media.example.org/late.m3u8',
      ),
    ],
  );

  testWidgets(
    'a late direct URL supplements a playing subscription and is available after failure',
    (tester) async {
      final app = _Theater(tester);
      final update = app.resolver.primary = Completer<WatchSession>();
      await app.show(english: true, audio: AudioTrack.sub);
      expect(app.backend.opened, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      await app.drain();
      await app.confirm();
      expect(app.backend.opened.single, endsWith('A1.m3u8'));
      update.complete(latePrimary());
      await app.drain();
      expect(app.backend.opened.single, endsWith('A1.m3u8'));
      expect(app.library.queries, 1);
      app.backend._events.error('source failed');
      await app.drain();
      expect(app.backend.opened.last, endsWith('late.m3u8'));
      expect(app.backend.starts.last, const Duration(milliseconds: 5500));
    },
  );

  testWidgets(
    'an earlier direct update beats the default subscription grace period',
    (tester) async {
      final app = _Theater(tester);
      final update = app.resolver.primary = Completer<WatchSession>();
      await app.show(english: true, audio: AudioTrack.sub);
      update.complete(latePrimary());
      await app.drain();
      expect(app.backend.opened.single, endsWith('late.m3u8'));
      expect(app.library.attempts, isEmpty);
    },
  );

  testWidgets('a delayed SUB snapshot never crosses a switch to DUB', (
    tester,
  ) async {
    final app = _Theater(tester);
    final update = app.resolver.primary = Completer<WatchSession>();
    await app.show(english: true, audio: AudioTrack.sub);
    await app.tap('Dub');
    update.complete(latePrimary());
    await app.drain();
    expect(app.backend.opened.single, endsWith('dub.m3u8'));
    final picker = await app.sources();
    expect(
      picker.items.map((item) => item.label),
      isNot(contains('Server 15')),
    );
  });

  testWidgets(
    'opening details cancels unresolved media until explicit resume',
    (tester) async {
      final app = _Theater(tester);
      app.library.failures['A1'] = SourceIssue.invalid;
      final late = app.library.delays['B1'] = Completer<void>();
      await app.show();
      expect(app.library.attempts, ['A1', 'B1']);
      await app.openDetails();
      late.complete();
      await app.drain();
      expect(app.backend.state.playing, isFalse);
      expect(app.backend.opened, isEmpty);
      await app.returnToTheater();
      await app.tap('Resume');
      expect(app.library.attempts, ['A1', 'B1', 'B1']);
      expect(app.backend.opened.single, endsWith('B1.m3u8'));
      expect(app.backend.state.playing, isTrue);
    },
  );

  testWidgets(
    'an outdated source picker only closes after the episode changes',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      final controls = tester.widget<CinemaControls>(
        find.byType(CinemaControls),
      );
      await app.sources();
      controls.onNext!();
      await app.drain();

      expect(find.byType(PlayerSourcePicker), findsNothing);
      const label = 'Episode changed. Close';
      final action = find.widgetWithText(NouveauButton, label);
      expect(
        tester.widget<NouveauButton>(action).variant,
        NouveauButtonVariant.text,
      );
      await app.tap(label);
      expect(find.text(label), findsNothing);
      expect(app.library.attempts, ['A1', 'A2']);
      expect(app.backend.state.playing, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'opening the source picker during load does not cancel playback',
    (tester) async {
      final app = _Theater(tester);
      final late = app.library.delays['A1'] = Completer<void>();
      await app.show();
      await app.tap('Playback source');
      late.complete();
      await app.drain();
      final picker = find.byType(PlayerSourcePicker);
      expect(picker, findsOneWidget);
      expect(app.backend.state.playing, isTrue);
      Navigator.of(tester.element(picker)).pop();
      await app.drain();
      expect(app.library.attempts, ['A1']);
    },
  );

  testWidgets(
    'a late native open stays silent while editing sources and resumes on return',
    (tester) async {
      final app = _Theater(tester);
      final late = app.backend.opening = Completer<void>();
      await app.show();
      await app.tap('Playback source');
      final picker = tester.widget<PlayerSourcePicker>(
        find.byType(PlayerSourcePicker),
      );
      picker.onManage!();
      await app.drain();
      late.complete();
      await app.drain();
      expect(app.backend.state.playing, isFalse);
      await app.returnToTheater();
      expect(app.backend.state.playing, isTrue);
      expect(app.library.attempts, ['A1', 'A1']);
    },
  );

  testWidgets('a late native open stays silent behind details', (tester) async {
    final app = _Theater(tester);
    final late = app.backend.opening = Completer<void>();
    await app.show();
    expect(app.backend.opened.single, endsWith('A1.m3u8'));
    await app.openDetails();
    late.complete();
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    expect(app.transports['A1']!.$1.isCancelled, isTrue);
    await app.returnToTheater();
    await app.tap('Resume');
    expect(app.backend.state.playing, isTrue);
  });

  testWidgets('details pauses a playing episode in place and keeps its timer', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.sleep('15 min');
    await app.openDetails();
    expect(app.backend.state.playing, isFalse);
    expect(app.transports['A1']!.$1.isCancelled, isFalse);
    await app.returnToTheater();
    expect(find.text('Resume'), findsNothing);
    await app.backend.play();
    await app.drain();
    expect(app.backend.state.playing, isTrue);
    expect(app.backend.opened, hasLength(1));
    await tester.pump(const Duration(minutes: 15));
    await app.drain();
    expect(app.backend.state.playing, isFalse);
  });

  testWidgets(
    'Resume honors a pending manual switch over the last good source',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      final late = app.library.delays['B1'] = Completer<void>();
      (await app.sources()).items[1].onPlay!();
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
      await app.openDetails();
      late.complete();
      await app.drain();
      await app.returnToTheater();
      expect(app.backend.state.playing, isFalse);
      await app.tap('Resume');
      expect(app.library.attempts, ['A1', 'B1', 'B1']);
      expect(app.backend.opened.last, endsWith('B1.m3u8'));
    },
  );

  testWidgets(
    'Resume retries only the explicitly chosen failed line after sleep',
    (tester) async {
      final app = _Theater(tester);
      for (final source in app.library.enabled) {
        app.library.failures['${source}1'] = SourceIssue.invalid;
      }
      await app.show();
      app.library.failures.clear();
      final late = app.library.delays['B1'] = Completer<void>();
      (await app.sources()).items[1].onPlay!();
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1', 'C1', 'D1', 'B1']);
      await app.sleep('15 min');
      await tester.pump(const Duration(minutes: 15));
      late.complete();
      await app.drain();
      expect(app.backend.state.playing, isFalse);
      await app.tap('Resume');
      expect(app.library.attempts, ['A1', 'B1', 'C1', 'D1', 'B1', 'B1']);
      expect(app.backend.state.playing, isTrue);
      final picker = await app.sources();
      expect(picker.items.first.failed, isTrue);
    },
  );

  testWidgets('Resume stays online after opting out of a failed download', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.downloads.cached = 1;
    await app.show();
    app.backend._events.error('invalid media');
    await app.drain();
    await app.drain();
    expect(app.backend.opened.single, endsWith('/cache/playlist.m3u8'));
    final late = app.library.delays['A1'] = Completer<void>();
    (await app.sources()).onOnline!();
    await app.drain();
    expect(app.library.attempts, ['A1']);
    await app.openDetails();
    late.complete();
    await app.drain();
    await app.returnToTheater();
    await app.tap('Resume');
    expect(app.backend.opened.last, endsWith('A1.m3u8'));
  });

  testWidgets('disabling a paused source in settings cannot start another', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.backend.pause();
    await app.drain();
    (await app.sources()).onManage!();
    await app.drain();
    app.library.disable('A');
    await app.drain();
    await app.returnToTheater();
    expect(app.backend.state.playing, isFalse);
    expect(app.library.attempts, ['A1']);
    await app.tap('Resume');
    expect(app.library.attempts, ['A1', 'B1']);
    expect(app.backend.state.playing, isTrue);
    expect(app.backend.starts.last, const Duration(milliseconds: 5500));
  });

  testWidgets(
    'Resume skips a disabled pending source without autoplaying on return',
    (tester) async {
      final app = _Theater(tester);
      final late = app.library.delays['A1'] = Completer<void>();
      await app.show();
      await app.openDetails();
      app.library.disable('A');
      late.complete();
      await app.drain();
      await app.returnToTheater();
      expect(app.backend.state.playing, isFalse);
      await app.tap('Resume');
      expect(app.library.attempts, ['A1', 'B1']);
      expect(app.backend.state.playing, isTrue);
    },
  );

  testWidgets(
    'Resume falls back if the previous source no longer lists the episode',
    (tester) async {
      final app = _Theater(tester);
      final late = app.library.delays['A1'] = Completer<void>();
      await app.show();
      await app.openDetails();
      app.library.searchFailures['A'] = SourceIssue.missing;
      late.complete();
      await app.drain();
      await app.returnToTheater();
      await app.tap('Resume');
      expect(app.library.attempts, ['A1', 'B1']);
      expect(app.backend.opened.single, endsWith('B1.m3u8'));
    },
  );

  testWidgets('choosing another episode drops a suspended manual switch', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    final late = app.library.delays['B1'] = Completer<void>();
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    await app.openDetails();
    await app.returnToTheater();
    // The resume overlay covers the video. The episode list remains usable.
    final strip = tester.widget<NouveauEpisodeStrip>(
      find.byType(NouveauEpisodeStrip),
    );
    strip.onSelectEpisode(strip.episodes[1]);
    await app.drain();
    late.complete();
    await app.drain();
    expect(app.library.attempts, ['A1', 'B1', 'A2']);
    expect(app.backend.opened.last, endsWith('A2.m3u8'));
  });

  for (final editing in [false, true]) {
    testWidgets(
      'interrupted local startup remains offline after ${editing ? "settings" : "details"}',
      (tester) async {
        final app = _Theater(tester);
        app.downloads.cached = 1;
        final late = app.backend.opening = Completer<void>();
        await app.show();
        if (editing) {
          (await app.sources()).onManage!();
          await app.drain();
        } else {
          await app.openDetails();
        }
        late.complete();
        await app.drain();
        expect(app.backend.state.playing, isFalse);
        await app.returnToTheater();
        if (!editing) await app.tap('Resume');
        expect(app.backend.state.playing, isTrue);
        expect(app.backend.opened, hasLength(2));
        expect(app.backend.opened.last, endsWith('/cache/playlist.m3u8'));
        expect(app.library.queries, 0);
        expect(app.resolver.requests, isEmpty);
      },
    );
  }

  testWidgets('a warning before pausing cannot resume via fallback', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend._events.error('tcp: temporary error');
    await tester.pump(const Duration(milliseconds: 100));
    await app.backend.pause();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    expect(app.library.attempts, ['A1']);
  });

  testWidgets(
    'a gateway rejection during paused startup cannot start a replacement',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.backend.pause();
      await tester.pump();
      app.transports['A1']!.$2(SourceIssue.blocked, startup: true);
      await app.drain();
      expect(app.backend.state.playing, isFalse);
      expect(app.library.attempts, ['A1']);
      await app.backend.play();
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
      expect(app.backend.state.playing, isTrue);
    },
  );

  testWidgets(
    'a backward seek with continued playback cancels a stale warning',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      app.backend.tick(const Duration(seconds: 48));
      await tester.pump();
      app.backend._events.error('tcp: temporary error');
      await tester.pump();
      await app.backend.seek(const Duration(seconds: 18));
      await tester.pump();
      app.backend.tick(const Duration(milliseconds: 18300));
      await tester.pump(const Duration(milliseconds: 300));
      app.backend.tick(const Duration(milliseconds: 18600));
      await tester.pump(const Duration(milliseconds: 300));
      await app.drain();
      expect(app.library.attempts, ['A1']);
    },
  );

  testWidgets('a stalled alternate origin gets a fresh startup deadline', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.resolver.origins = [
      'https://alt-1.example.org',
      'https://alt-2.example.org',
    ];
    await app.show(english: true);
    await app.confirm();
    app.backend._events.error('failed to load video');
    await app.drain();
    expect(app.backend.opened.last, contains('alt-1.example.org'));
    await tester.pump(const Duration(seconds: 5));
    await app.drain();
    expect(app.backend.opened.last, contains('alt-2.example.org'));
    expect(app.backend.starts, const [
      null,
      Duration(milliseconds: 5500),
      Duration(milliseconds: 5500),
    ]);
    expect(app.backend.seeks, isEmpty);
  });

  testWidgets('SUB waits for a progressing Server 15 but leaves a frozen one', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.resolver.subSources = true;
    await app.show(english: true, audio: AudioTrack.sub);
    expect(app.backend.opened.single, endsWith('sub-15.m3u8'));
    app.backend.buffer(true);
    await tester.pump(const Duration(seconds: 4));
    app.backend.state = app.backend.state.copyWith(
      buffer: const Duration(seconds: 4),
    );
    await tester.pump(const Duration(seconds: 5));
    expect(app.backend.opened, hasLength(1));
    app.backend.buffer(false);
    await app.confirm();
    expect(app.backend.opened, hasLength(1));
    // Freeze after a real start, including a previously confirmed line.
    app.backend.buffer(true);
    await tester.pump(const Duration(seconds: 9));
    await app.drain();
    expect(app.backend.opened.last, endsWith('sub-16.m3u8'));
    expect(app.backend.starts.last, const Duration(milliseconds: 5500));
    expect(app.backend.seeks, isEmpty);
    expect(app.resolver.requests, [AudioTrack.sub]);
  });

  testWidgets('a moving audio clock without video cannot promote a Dub line', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.resolver.origins = ['https://alt.example.org'];
    app.backend.video = false;
    await app.show(english: true);
    await app.confirm();
    expect(find.byType(NouveauCinemaLoadingOverlay), findsOneWidget);
    app.backend.tick(const Duration(seconds: 86));
    await app.drain();
    expect(app.controller.synced, isEmpty);
    expect(app.controller.progressFor('test-en'), isNull);
    app.backend.video = true;
    await tester.pump(const Duration(seconds: 5));
    await app.drain();
    expect(app.backend.opened.last, contains('alt.example.org'));
    expect(app.backend.seeks, isEmpty);
    expect(app.library.queries, 0);
  });

  testWidgets('a backend never entering playing still has a finite deadline', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.backend.startPlaying = false;
    await app.show();
    expect(find.byType(NouveauCinemaLoadingOverlay), findsOneWidget);
    app.backend.startPlaying = true;
    await tester.pump(const Duration(seconds: 6));
    await app.drain();
    expect(app.library.attempts, ['A1', 'B1']);
  });

  testWidgets('buffer noise is bounded without blacklisting the next episode', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    for (var i = 0; i < 3; i++) {
      app.backend.buffer(i.isEven);
      await tester.pump(const Duration(seconds: 2));
    }
    await app.drain();
    expect(app.library.attempts, ['A1', 'B1']);
    await app.nextEpisode();
    expect(app.library.attempts.last, 'A2');
  });

  testWidgets('a partially started stream cannot stall indefinitely', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    for (var i = 0; i < 4; i++) {
      app.backend.tick(Duration(milliseconds: i * 500));
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump(const Duration(seconds: 9));
    await app.drain();
    expect(app.library.attempts, ['A1', 'B1']);
  });

  testWidgets('a long pause or background interval is not a frozen stream', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.backend.pause();
    await tester.pump(const Duration(minutes: 2));
    expect(app.library.attempts, ['A1']);
    await app.backend.play();
    app.backend.buffer(true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(minutes: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect(app.library.attempts, ['A1']);
    await tester.pump(const Duration(seconds: 5));
    await app.drain();
    expect(app.library.attempts, ['A1', 'B1']);
  });

  testWidgets(
    'a failed seek on the second source preserves the original target',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      app.backend.tick(const Duration(seconds: 42));
      await tester.pump();
      app.backend.video = false;
      app.backend._events.error('failed to load video');
      await app.drain();
      expect(app.backend.starts.last, const Duration(seconds: 42));
      expect(app.backend.seeks, isEmpty);
      app.backend.video = true;
      app.backend.state = app.backend.state.copyWith(width: 1280, height: 720);
      app.backend.tick(const Duration(seconds: 4));
      await tester.pump();
      app.backend._events.error('failed to load video');
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1', 'C1']);
      expect(app.backend.starts.last, const Duration(seconds: 42));
      expect(app.backend.seeks, const [Duration(seconds: 42)]);
    },
  );

  testWidgets('early EOF cannot resume playback behind details', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend.state = app.backend.state.copyWith(
      playing: false,
      completed: true,
    );
    app.backend._events.playing(false);
    app.backend._events.complete();
    await tester.pump();
    await app.openDetails();
    await tester.pump(const Duration(seconds: 32));
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    expect(app.library.attempts, ['A1']);
  });

  testWidgets('late resolution in background waits for explicit resume', (
    tester,
  ) async {
    final app = _Theater(tester);
    final gate = app.library.delays['A1'] = Completer<void>();
    await app.show();
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    await tester.pump();
    gate.complete();
    await app.drain();
    await tester.pump(const Duration(minutes: 1));
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await app.drain();
    expect(app.backend.opened, isEmpty);
    expect(app.controller.synced, isEmpty);
    await app.tap('Resume');
    expect(app.backend.opened.single, endsWith('A1.m3u8'));
  });

  testWidgets(
    'a late gateway failure waits for foreground before replacement',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      app.transports['A1']!.$2(SourceIssue.blocked, startup: true);
      await app.drain();
      expect(app.library.attempts, ['A1']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
    },
  );

  testWidgets(
    'seeking back during a long rebuffer resets its high water mark',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      app.backend.tick(const Duration(seconds: 89));
      app.backend.state = app.backend.state.copyWith(
        buffer: const Duration(seconds: 92),
      );
      await tester.pump(const Duration(seconds: 2));
      app.backend.buffer(true);
      await tester.pump(const Duration(seconds: 6));
      await app.backend.seek(const Duration(seconds: 23));
      app.backend.state = app.backend.state.copyWith(
        buffer: const Duration(seconds: 26),
      );
      await tester.pump(const Duration(seconds: 4));
      await app.drain();
      expect(app.library.attempts, ['A1']);
      await tester.pump(const Duration(seconds: 5));
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
      expect(app.backend.starts.last, const Duration(seconds: 23));
    },
  );

  testWidgets('one live badge from discovery through failover and buffering', (
    tester,
  ) async {
    final app = _Theater(tester);
    final search = app.library.searching = Completer<void>();
    final first = app.library.delays['A1'] = Completer<void>();
    final second = app.library.delays['B1'] = Completer<void>();
    app.library.failures['A1'] = SourceIssue.invalid;
    await app.show(
      width: 320,
      height: 640,
      scale: 1.5,
      language: AppLanguage.zh,
    );

    final status = find.byType(NouveauCinemaLoadingOverlay);
    void check(IconData icon, String title, [String? source]) {
      expect(status, findsOneWidget);
      final panel = tester.widget<NouveauCinemaLoadingOverlay>(status);
      expect(panel.icon, icon);
      expect(panel.label, title);
      expect(panel.detail, source);
      expect(tester.takeException(), isNull);
    }

    check(Icons.radar_rounded, '正在查找片源', '0 / 4');
    search.complete();
    await app.drain();
    check(Icons.link_rounded, '正在连接', 'A · Main');
    app.backend.buffer(true);
    first.complete();
    await app.drain();
    check(Icons.swap_horiz_rounded, '正在切换线路', 'B · Main');
    second.complete();
    await app.drain();
    check(Icons.play_arrow_rounded, '正在缓冲');
    app.backend.tick(const Duration(milliseconds: 250));
    await app.drain();
    expect(status, findsNothing);
    app.backend.buffer(true);
    await app.drain();
    check(Icons.play_arrow_rounded, '正在缓冲');
    app.backend.buffer(false);
    await app.drain();
    expect(status, findsNothing);
  });

  testWidgets(
    'prepare a manual replacement while the decoder stops, but never open it early',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      const position = Duration(milliseconds: 37650);
      app.backend.tick(position);
      final picker = await app.sources();
      final before = app.backend.stops;
      final stop = app.backend.stopping = Completer<void>();
      picker.items[1].onPlay!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(app.library.attempts, ['A1', 'B1']);
      expect(app.backend.stops, before + 1);
      expect(app.backend.opened, hasLength(1));
      stop.complete();
      await app.drain();
      expect(app.backend.opened.last, endsWith('B1.m3u8'));
      expect(app.backend.starts, const [null, position]);
      expect(app.backend.stops, before + 1);
    },
  );

  Future<_Theater> doubleTapForward(WidgetTester tester) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend.tick(const Duration(seconds: 42));
    await tester.pump();
    final video = tester.getRect(find.byType(CinemaControls).first);
    final right = video.center.translate(video.width / 3, 0);
    await tester.tapAt(right);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(right);
    await tester.pump(const Duration(milliseconds: 20));
    return app;
  }

  testWidgets(
    'recording from More leaves playback alone and applies to the open episode',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      await app.openMore();
      await app.tap('Shortcuts & gestures');
      await app.tap('Play / pause');
      await app.tap('Clear');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await app.drain();
      await app.tap('Save');
      await app.tap('Done');
      await app.closeMore();
      expect(find.text('Shortcuts & gestures'), findsNothing);
      expect(app.backend.state.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await app.drain();
      expect(app.backend.state.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await app.drain();
      expect(app.backend.state.playing, isFalse);
    },
  );

  testWidgets(
    'theater double tap pauses and resumes, speed keys follow the menu',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      final video = find.byType(CinemaControls).first;
      expect(app.backend.state.playing, isTrue);
      for (final playing in [false, true]) {
        await tester.tap(video);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(video);
        await app.drain();
        expect(app.backend.state.playing, playing);
      }
      expect(app.backend.seeks, isEmpty);
      for (final (key, rate) in [
        (LogicalKeyboardKey.keyD, 1.25),
        (LogicalKeyboardKey.keyA, 1.0),
        (LogicalKeyboardKey.keyA, .75),
        (LogicalKeyboardKey.keyS, 1.0),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(app.backend.state.rate, rate);
        expect(
          tester
              .widget<NouveauCinemaSpeedPopupButton>(
                find.byType(NouveauCinemaSpeedPopupButton).first,
              )
              .currentRate,
          rate,
        );
      }
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets('a right double tap still seeks forward once', (tester) async {
    final app = await doubleTapForward(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(app.backend.seeks, const [Duration(seconds: 52)]);
  });

  testWidgets('a later swipe supersedes a double tap still in flight', (
    tester,
  ) async {
    final app = await doubleTapForward(tester);
    final prior = app.backend.seeks.toList();
    final (finger, target) = await app.beginSwipe(backward: true);
    await app.releaseSwipe(finger);
    expect(app.backend.seeks, [...prior, target]);
    expect(app.backend.state.position, target);
  });

  testWidgets('a double tap cannot carry over to the next episode', (
    tester,
  ) async {
    final app = await doubleTapForward(tester);
    final prior = app.backend.seeks.toList();
    app.backend.finish();
    await app.drain();
    await tester.pump(const Duration(seconds: 3));
    expect(app.library.attempts, ['A1', 'A2']);
    expect(app.backend.seeks, prior);
    expect(app.backend.state.position, Duration.zero);
  });

  testWidgets('a backward swipe supersedes an unconfirmed source start', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    const point = Duration(milliseconds: 42513);
    app.backend.tick(point);
    await app.drain();
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    expect(app.backend.starts, const [null, point]);

    // No clock event from the new source yet. The user's seek must not be
    // mistaken for a backend ignoring Media.start and corrected to point.
    final (finger, target) = await app.beginSwipe(backward: true);
    expect(target, lessThan(point));
    await app.releaseSwipe(finger);
    expect(app.backend.seeks, [target]);
    expect(app.backend.state.position, target);
  });

  for (final nextEpisode in [false, true]) {
    testWidgets(
      'a pending swipe cannot seek the next ${nextEpisode ? "episode" : "source"}',
      (tester) async {
        final app = _Theater(tester);
        await app.show();
        await app.confirm();
        app.backend.tick(const Duration(seconds: 42));
        await tester.pump();
        final (finger, _) = await app.beginSwipe();
        if (nextEpisode) {
          app.backend.finish();
        } else {
          app.backend._events.error('Connection interrupted');
        }
        await app.drain();
        expect(app.library.attempts, ['A1', nextEpisode ? 'A2' : 'B1']);
        expect(find.byType(NouveauCinemaSeekHud), findsNothing);
        await app.releaseSwipe(finger);
        expect(app.backend.seeks, isEmpty);
      },
    );
  }

  testWidgets('a paused swipe to the end cannot autoplay the next episode', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.backend.pause();
    final end = app.backend.length;
    final from = end - const Duration(seconds: 2);
    app.backend.tick(from);
    await tester.pump();
    final (finger, target) = await app.beginSwipe();
    expect(target, greaterThan(from));
    expect(target, lessThanOrEqualTo(end));
    await app.releaseSwipe(finger);
    expect(app.backend.seeks, [target]);
    if (target == end) app.backend.finish();
    await app.drain();
    expect(app.library.attempts, ['A1']);
    expect(app.backend.state.playing, isFalse);
  });

  testWidgets('backgrounding cancels a swipe even when released after resume', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    final (finger, _) = await app.beginSwipe();
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    await tester.pump();
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(NouveauCinemaSeekHud), findsNothing);
    await app.releaseSwipe(finger);
    expect(app.backend.seeks, isEmpty);
  });

  testWidgets('sleep expiry cancels an unfinished swipe without resuming', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.sleep('15 min');
    // Pause the fake clock's player until just before the deadline so a
    // legitimate stall timeout does not replace the source first.
    await app.backend.pause();
    await tester.pump(const Duration(minutes: 14, seconds: 56));
    await app.backend.play();
    await tester.pump();
    final (finger, _) = await app.beginSwipe();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.byType(NouveauCinemaSeekHud), findsNothing);
    await app.releaseSwipe(finger);
    expect(app.backend.seeks, isEmpty);
    expect(app.backend.state.playing, isFalse);
    expect(app.library.attempts, ['A1']);
  });

  testWidgets('a deliberate seek to zero is retained across a manual handoff', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend.tick(const Duration(seconds: 51));
    await app.drain();
    await tester.pump(const Duration(seconds: 6));
    await app.backend.seek(Duration.zero);
    await app.drain();
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    app.backend._events.duration(app.backend.length);
    await app.drain();
    expect(app.backend.opened.last, endsWith('B1.m3u8'));
    expect(app.backend.starts, [null, null]);
    expect(app.backend.seeks, [Duration.zero]);
  });

  testWidgets('only the current episode inherits a precise manual handoff', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    const point = Duration(milliseconds: 42513);
    app.backend.tick(point);
    await app.drain();
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    expect(app.backend.starts, const [null, point]);
    expect(app.backend.state.position, point);
    app.backend._events.duration(app.backend.length);
    await app.confirm();
    expect(app.backend.seeks, isEmpty);
    await app.nextEpisode();
    expect(app.backend.starts.last, isNull);
    expect(app.backend.state.position, Duration.zero);
    expect(app.backend.seeks, isEmpty);
  });

  testWidgets('a player ignoring the start offset gets just one correction', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend.ignoreStart = true;
    const point = Duration(milliseconds: 19137);
    app.backend.tick(point);
    await app.drain();
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    expect(app.backend.starts.last, point);
    app.backend.tick(Duration.zero);
    await app.drain();
    expect(app.backend.seeks, isEmpty);
    app.backend.tick(const Duration(milliseconds: 350));
    await app.drain();
    app.backend._events.duration(app.backend.length);
    await app.confirm();
    expect(app.backend.seeks, const [point]);
    expect(app.backend.state.position, greaterThan(point));
  });

  testWidgets(
    'a shorter replacement cannot skip straight to the next episode',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      app.backend.tick(const Duration(seconds: 40));
      await app.drain();
      app.backend.length = const Duration(seconds: 20);
      (await app.sources()).items[1].onPlay!();
      await app.drain();
      app.backend._events.complete();
      await app.drain();
      expect(app.backend.seeks, isEmpty);
      expect(app.backend.starts, const [null, Duration(seconds: 40), null]);
      expect(app.backend.opened.last, app.backend.opened[1]);
      expect(app.library.attempts, ['A1', 'B1']);
      expect(app.backend.opened.last, endsWith('B1.m3u8'));
      expect(app.controller.synced, isEmpty);
    },
  );

  testWidgets('a timestamp before duration cannot sync the clamped end', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend.tick(const Duration(milliseconds: 42500));
    await app.drain();
    app.backend.length = Duration.zero;
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    app.backend.tick(const Duration(milliseconds: 42500));
    await tester.pump();
    app.backend.length = const Duration(seconds: 44);
    app.backend._events.duration(app.backend.length);
    app.backend._events.complete();
    await app.drain();
    expect(app.backend.starts, const [
      null,
      Duration(milliseconds: 42500),
      null,
    ]);
    expect(app.backend.state.position, Duration.zero);
    expect(app.backend.state.playing, isTrue);
    expect(app.library.attempts, ['A1', 'B1']);
    expect(app.controller.synced, isEmpty);
    expect(app.backend.seeks, isEmpty);
  });

  testWidgets('a late timeline cannot reopen a canceled handoff', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    app.backend.tick(const Duration(seconds: 42));
    await app.drain();
    app.backend.length = Duration.zero;
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    await app.openDetails();
    app.backend._events.duration(const Duration(seconds: 18));
    await app.drain();
    expect(app.backend.starts, const [null, Duration(seconds: 42)]);
    expect(app.backend.state.playing, isFalse);
    expect(app.controller.synced, isEmpty);
    await app.returnToTheater();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('manual switching shows the new line and remains actionable', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show(width: 760, height: 380);
    await app.confirm();
    final loading = app.library.delays['B1'] = Completer<void>();
    await app.tap('Playback source');
    final picker = tester.widget<PlayerSourcePicker>(
      find.byType(PlayerSourcePicker),
    );
    picker.items[1].onPlay!();
    await app.drain();
    expect(find.text('Switching source'), findsOneWidget);
    final panel = tester.widget<NouveauCinemaLoadingOverlay>(
      find.byType(NouveauCinemaLoadingOverlay),
    );
    expect(panel.detail, 'B · Main');
    loading.complete();
    await app.drain();
    await app.confirm();
    expect(find.byType(NouveauCinemaLoadingOverlay), findsNothing);
    expect(app.backend.opened.last, endsWith('B1.m3u8'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sleep after episode consumes repeated completion notifications',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.confirm();
      await app.sleep('After ep');
      app.backend.finish();
      await app.drain();
      expect(app.backend.state.playing, isFalse);
      // Web players may expose ended=true on several consecutive clock polls.
      app.backend.finish();
      await app.drain();
      expect(app.library.attempts, ['A1']);
      await app.nextEpisode();
      expect(app.backend.opened.last, endsWith('A2.m3u8'));
      expect(app.backend.state.playing, isTrue);
    },
  );

  testWidgets('sleep timer prevents a delayed load from restarting playback', (
    tester,
  ) async {
    final app = _Theater(tester);
    final late = app.library.delays['A2'] = Completer<void>();
    await app.show();
    await app.sleep('15 min');
    await app.nextEpisode();
    expect(app.library.attempts.last, 'A2');
    await tester.pump(const Duration(minutes: 15));
    late.complete();
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    expect(app.backend.opened, hasLength(1));
    await app.tap('Resume');
    expect(app.backend.opened.last, endsWith('A2.m3u8'));
  });

  testWidgets('sleep expiry pauses normal playback, and play is reversible', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.sleep('15 min');
    // Model an actively playing episode throughout this time jump. A frozen
    // clock for fourteen minutes should now have switched sources instead.
    const duration = Duration(minutes: 20);
    app.backend.state = app.backend.state.copyWith(duration: duration);
    app.backend._events.duration(duration);
    final clock = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (app.backend.state.playing) {
        app.backend.tick(Duration(seconds: 5 + 5 * timer.tick));
      }
    });
    addTearDown(clock.cancel);
    await tester.pump(const Duration(minutes: 14));
    expect(app.backend.state.playing, isTrue);
    await tester.pump(const Duration(minutes: 1));
    clock.cancel();
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    app.backend._events.error('Failed to load media');
    await app.drain();
    expect(app.library.attempts, ['A1']);
    await app.backend.play();
    await app.confirm();
    app.backend.finish();
    await app.drain();
    expect(app.backend.opened.last, endsWith('A2.m3u8'));
  });

  testWidgets('a native open completing after sleep cannot start audio', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.confirm();
    await app.sleep('15 min');
    await tester.pump(const Duration(minutes: 14, seconds: 54));
    final late = app.backend.opening = Completer<void>();
    final strip = tester.widget<NouveauEpisodeStrip>(
      find.byType(NouveauEpisodeStrip),
    );
    strip.onSelectEpisode(strip.episodes[1]);
    await app.drain();
    expect(app.backend.opened.last, endsWith('A2.m3u8'));
    await tester.pump(const Duration(seconds: 6));
    late.complete();
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    await app.tap('Resume');
    expect(app.backend.state.playing, isTrue);
  });

  testWidgets('a stale completion cannot consume the next sleep timer', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show();
    await app.sleep('After ep');
    await app.nextEpisode();
    app.backend._events.complete();
    await app.drain();
    expect(app.backend.state.playing, isTrue);
    await app.confirm();
    app.backend.finish();
    await app.drain();
    expect(app.backend.state.playing, isFalse);
    expect(app.library.attempts, ['A1', 'A2']);
  });

  const show = BangumiSubject(id: 42, name: 'Test series');
  const first = BangumiEpisode(id: 4201, subjectId: 42, ep: 1);
  const second = BangumiEpisode(id: 4202, subjectId: 42, ep: 2);
  const special = BangumiEpisode(id: 4210, subjectId: 42, type: 1, sort: 1.5);

  testWidgets(
    'Bangumi gaps never auto-skip or start a new source search offline',
    (tester) async {
      final app = _Theater(tester);
      app.downloads.cached = 1;
      final detail = show.playback(const [], sourceNumbers: [1, 3]);
      await app.show(metadata: detail);
      await app.confirm();
      app.backend.tick(const Duration(seconds: 96));
      await app.drain();
      await tester.pump(const Duration(seconds: 5));
      expect(app.controller.progressFor(detail.slug)?.progressRatio, .96);
      expect(nextBgmEpisode(app.controller, detail)?.number, 1);
      app.backend.finish();
      await app.drain();
      expect(app.library.queries, 0);
      await app.showControls();
      expect(find.byType(NouveauCinemaNextButton), findsNothing);
      final strip = tester.widget<NouveauEpisodeStrip>(
        find.byType(NouveauEpisodeStrip),
      );
      strip.onSelectEpisode(strip.episodes.last);
      await app.drain();
      expect(app.library.attempts, ['A3']);
    },
  );

  testWidgets(
    'Bangumi specials between consecutive main episodes do not block autoplay',
    (tester) async {
      final app = _Theater(tester);
      final detail = show.playback(const [first, special, second]);
      await app.show(metadata: detail);
      await app.confirm();
      app.backend.finish();
      await app.drain();
      expect(app.library.attempts, ['A1', 'A2']);
      expect(nextBgmEpisode(app.controller, detail)?.number, 2);
    },
  );

  testWidgets(
    'A changed Bangumi chapter ID cannot advance an older local copy',
    (tester) async {
      final app = _Theater(tester);
      app.downloads.cached = 1;
      await app.show(
        metadata: show.playback(const [first, second]),
        watchUrl: bangumiWatchUrl(42, 9999, 1),
      );
      await app.confirm();
      app.backend.finish();
      await app.drain();
      expect(app.library.attempts, isEmpty);
      await app.showControls();
      expect(find.byType(NouveauCinemaNextButton), findsNothing);
    },
  );

  testWidgets('The English catalog keeps its own order across sparse numbers', (
    tester,
  ) async {
    final app = _Theater(tester);
    await app.show(
      english: true,
      metadata: const AnimeDetail(
        slug: 'test-en',
        infoUrl: 'https://9anime.ms/info/test-en',
        enTitle: 'Test series',
        jpTitle: 'テスト',
        posterUrl: '',
        episodes: [
          EpisodeItem(
            number: 1,
            title: 'First',
            watchUrl: 'https://9anime.ms/watch/test-en/1',
            hasDub: true,
          ),
          EpisodeItem(
            number: 3,
            title: 'Third',
            watchUrl: 'https://9anime.ms/watch/test-en/3',
            hasDub: true,
          ),
        ],
      ),
    );
    await app.showControls();
    expect(find.text('Next episode'), findsNothing);
    expect(find.byType(NouveauCinemaNextButton).hitTestable(), findsOneWidget);
    expect(app.resolver.requests, [AudioTrack.dub]);
    expect(app.library.queries, 0);
  });

  testWidgets(
    'confirmed source survives manual and automatic episode changes',
    (tester) async {
      final app = _Theater(tester);
      app.library.failures.addAll({
        'A1': SourceIssue.invalid,
        'B1': SourceIssue.unavailable,
        'C2': SourceIssue.network,
      });
      await app.show();
      expect(app.library.attempts, ['A1', 'B1', 'C1']);
      expect(app.library.requests.single.$1, 'bgm:42');
      expect(app.library.requests.single.$2, contains('Test series'));
      expect(app.backend.opened.single, endsWith('C1.m3u8'));
      expect(find.text('Dub'), findsNothing);
      await app.confirm();
      await app.nextEpisode();
      expect(app.library.attempts, ['A1', 'B1', 'C1', 'C2', 'D2']);
      await app.confirm();
      app.backend.finish();
      await app.drain();
      expect(app.backend.opened.last, endsWith('D3.m3u8'));
      expect(app.library.attempts, ['A1', 'B1', 'C1', 'C2', 'D2', 'D3']);
      expect(app.library.queries, 1);
      expect(app.controller.preferredSourceFor('bgm:42'), isNull);
      expect(app.controller.synced, [
        ('bgm:42', 2, bangumiWatchUrl(42, 4202, 2)),
      ]);
      expect(app.controller.progressFor('bgm:42')?.episodeNumber, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'the gateway isolates failures, cancellation and URLs by attempt',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      final first = app.transports['A1']!;
      expect(app.backend.opened.single, 'http://127.0.0.1:12345/A1.m3u8');
      expect(app.backend.properties['http-proxy'], 'direct://');
      expect(app.backend.requestHeaders.single, isEmpty);
      app.backend.buffer(true);
      first.$2(SourceIssue.blocked, startup: false);
      await app.drain();
      expect(app.library.attempts, ['A1']);
      first.$2(SourceIssue.blocked, startup: true);
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
      expect(first.$1.isCancelled, isTrue);
      first.$2(SourceIssue.offline, startup: true);
      await app.drain();
      expect(app.backend.opened.last, 'http://127.0.0.1:12345/B1.m3u8');
      expect(app.transports['B1']!.$1.isCancelled, isFalse);
      await app.nextEpisode();
      expect(app.transports['B1']!.$1.isCancelled, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a player without the required proxy controls never opens a subscription',
    (tester) async {
      final app = _Theater(tester);
      app.backend.rejectProxy = true;
      await app.show();
      expect(app.backend.opened, isEmpty);
      expect(app.transports['A1']!.$1.isCancelled, isTrue);
      expect(find.text('Cannot safely open this source.'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late source is ignored after manual episode change', (
    tester,
  ) async {
    final app = _Theater(tester);
    final late = app.library.delays['A1'] = Completer<void>();
    await app.show();
    expect(app.library.attempts, ['A1']);
    await app.nextEpisode();
    expect(app.library.attempts, ['A1', 'A2']);
    late.complete();
    await app.drain();
    expect(app.backend.opened.single, endsWith('A2.m3u8'));
    expect(tester.takeException(), isNull);
  });

  for (final issue in [SourceIssue.limited, SourceIssue.verification]) {
    testWidgets(
      'a refused episode lookup skips duplicate channels only for this attempt ($issue)',
      (tester) async {
        final app = _Theater(tester);
        app.library
          ..sharedChannel = true
          ..refusedLookup = issue;
        await app.show();
        expect(app.library.attempts, ['A1', 'B1']);
        final picker = await app.sources();
        expect(picker.items[0].failed, isTrue);
        expect(picker.items[1].failed, isTrue);
        expect(picker.items[2].active, isTrue);
        picker.items[1].onPlay!();
        await app.drain();
        expect(app.library.attempts, ['A1', 'B1', 'Mirror1']);
        await app.nextEpisode();
        expect(app.library.attempts.last, 'A2');
      },
    );

    testWidgets(
      'a media server refusal leaves other channels available ($issue)',
      (tester) async {
        final app = _Theater(tester);
        app.library.sharedChannel = true;
        await app.show();
        app.backend.buffer(true);
        app.transports['A1']!.$2(issue, startup: true);
        await app.drain();
        expect(app.library.attempts, ['A1', 'Mirror1']);
        expect(app.backend.opened.last, endsWith('Mirror1.m3u8'));
      },
    );
  }

  testWidgets('failed source can be selected apart from the saved preference', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.library.failures['A1'] = SourceIssue.invalid;
    await app.show();
    await app.tap('Playback source');
    final picker = tester.widget<PlayerSourcePicker>(
      find.byType(PlayerSourcePicker),
    );
    expect(picker.items.first.failed, isTrue);
    expect(picker.items[1].active, isTrue);
    picker.items[2].onPin!();
    await app.drain();
    expect(app.controller.preferredSourceFor('bgm:42'), 'sub:C:line-C');
    app.library.failures.clear();
    picker.items.first.onPlay!();
    await app.drain();
    expect(app.library.attempts, ['A1', 'B1', 'A1']);
    await app.confirm();
    await app.nextEpisode();
    expect(app.library.attempts.last, 'C2');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'failure exhaustion stops, explicit retry performs just one more scan',
    (tester) async {
      final app = _Theater(tester);
      for (final id in app.library.enabled) {
        app.library.failures['${id}1'] = SourceIssue.unavailable;
      }
      await app.show(width: 320, height: 690, scale: 1.55);
      expect(app.library.attempts, ['A1', 'B1', 'C1', 'D1']);
      await tester.pump(const Duration(minutes: 2));
      expect(app.library.queries, 1);
      expect(app.backend.opened, isEmpty);
      expect(find.text('No more sources to try.'), findsWidgets);
      app.library.failures.clear();
      await app.tap('Retry');
      expect(app.library.queries, 2);
      expect(app.backend.opened.single, endsWith('A1.m3u8'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'zero sources shows setup, no searches or calls to legacy resolver',
    (tester) async {
      final app = _Theater(tester);
      app.library.enabled.clear();
      await app.show(width: 320, height: 680, scale: 1.6);
      expect(find.text('Manage sources'), findsWidgets);
      expect(find.text('No sources enabled.'), findsWidgets);
      expect(app.library.queries, 0);
      expect(app.resolver.requests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shared network outage pauses attempts until user retries', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.library.failures['A1'] = SourceIssue.offline;
    await app.show();
    expect(app.library.attempts, ['A1']);
    app.library.failures.clear();
    await app.tap('Retry');
    expect(app.library.attempts, ['A1', 'A1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled source and late completion cannot reopen stale media', (
    tester,
  ) async {
    final app = _Theater(tester);
    final stale = app.library.delays['A1'] = Completer<void>();
    await app.show();
    app.library.disable('A');
    await app.drain();
    stale.complete();
    await app.drain();
    expect(app.library.queries, 2);
    expect(app.library.attempts, ['A1', 'B1']);
    expect(app.backend.opened, [endsWith('B1.m3u8')]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cached episode uses only local media and online fallback stays opt-in',
    (tester) async {
      final app = _Theater(tester);
      app.downloads.cached = 1;
      await app.show();
      expect(app.backend.opened.single, endsWith('/cache/playlist.m3u8'));
      expect(app.library.queries, 0);
      expect(app.resolver.requests, isEmpty);
      await app.confirm();
      await app.nextEpisode();
      expect(app.library.queries, 1);
      expect(app.library.attempts, ['A2']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'player error coalescing, resume on replacement and paused startup',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      await app.backend.pause();
      await tester.pump();
      await tester.pump(const Duration(seconds: 13));
      expect(app.library.attempts, ['A1']);
      app.backend.buffer(true);
      await app.backend.play();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(app.library.attempts, ['A1']);
      app.backend.buffer(false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
      app.backend._events.error('temporary warning');
      await tester.pump();
      app.backend.tick(const Duration(seconds: 35));
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1']);
      app.backend._events.error('invalid media');
      app.backend._events.error('invalid media');
      await app.drain();
      expect(app.library.attempts, ['A1', 'B1', 'C1']);
      expect(app.library.requests.single.$1, 'bgm:42');
      expect(app.library.requests.single.$2, contains('Test series'));
      expect(app.backend.starts.last, const Duration(seconds: 35));
      expect(tester.takeException(), isNull);
    },
  );

  for (final state in ['paused', 'buffering', 'starting']) {
    testWidgets(
      'AniList waits for real playback after a high position while $state',
      (tester) async {
        mockCredentials();
        final tracking = _AniListTracking();
        final app = _Theater(tester, aniList: tracking.api);
        await app.show(english: true);
        if (state != 'starting') await app.confirm();
        if (state == 'paused') await app.backend.pause();
        if (state == 'buffering') app.backend.buffer(true);
        await app.drain();
        app.backend._events.duration(app.backend.length);
        await app.backend.seek(const Duration(seconds: 85));
        await app.drain();
        final beforePlayback = (tracking.checks, tracking.writes.length);

        if (state == 'paused') await app.backend.play();
        if (state == 'buffering') app.backend.buffer(false);
        await app.confirm();
        await app.drain();
        expect(beforePlayback, (0, 0));
        expect(tracking.checks, 1);
        expect(tracking.writes.single, {
          'entryId': 101,
          'status': 'COMPLETED',
          'progress': 1,
          'private': true,
        });
        expect(app.controller.synced, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final advance in [true, false]) {
    testWidgets(
      'A failed AniList check delays only its own episode and tracker (advance: $advance)',
      (tester) async {
        mockCredentials();
        final pending = Completer<Map<String, dynamic>>();
        final tracking = _AniListTracking(
          episodes: 3,
          firstCheck: pending.future,
        );
        final app = _Theater(tester, aniList: tracking.api);
        await app.show(english: true);
        await app.confirm();
        app.backend.tick(const Duration(seconds: 85));
        await app.drain();
        expect(tracking.checks, 1);

        if (advance) {
          tester.widget<CinemaControls>(find.byType(CinemaControls)).onNext!();
          await app.drain();
          await app.confirm();
        }
        pending.complete({'Media': null});
        await app.drain();
        expect(
          find.textContaining('AniList sync failed'),
          advance ? findsNothing : findsOneWidget,
        );
        app.backend.tick(const Duration(seconds: 86));
        await app.drain();
        if (advance) {
          expect(tracking.checks, 2);
          expect(tracking.writes.single['progress'], 2);
        } else {
          expect(tracking.checks, 1);
          expect(tracking.writes, isEmpty);
          await app.controller.setViewingMode(
            ViewingMode.english,
            tracker: TrackingService.bangumi,
          );
          app.controller.bangumiMatched = false;
          await app.controller.linkBangumi('test-en', 42);
          app.backend.tick(const Duration(seconds: 87));
          await app.drain();
          expect(app.controller.synced, hasLength(1));
          expect(app.controller.synced.single.$2, 1);
          await app.controller.setViewingMode(
            ViewingMode.english,
            tracker: TrackingService.aniList,
          );
          app.backend.tick(const Duration(seconds: 88));
          await app.drain();
          expect(tracking.checks, 1);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'English Dub never silently switches to a subscription and unlinked progress stays local',
    (tester) async {
      final app = _Theater(tester);
      await app.show(english: true);
      expect(app.resolver.requests, [AudioTrack.dub]);
      expect(app.library.queries, 0);
      expect(app.backend.opened.single, endsWith('dub.m3u8'));
      await app.confirm();
      app.backend.tick(const Duration(seconds: 85));
      await app.drain();
      expect(app.controller.synced, isEmpty);
      await app.controller.linkBangumi('test-en', 42);
      await app.backend.pause();
      await app.backend.seek(const Duration(milliseconds: 85500));
      await app.drain();
      expect(app.controller.synced, isEmpty);
      await app.backend.play();
      app.backend.tick(const Duration(seconds: 86));
      await app.drain();
      expect(app.controller.synced, [
        ('test-en', 1, 'https://9anime.ms/watch/test-en/1'),
      ]);
      await app.controller.linkBangumi('test-en', null);
      await app.tap('Sub');
      await app.drain();
      expect(app.resolver.requests, [AudioTrack.dub, AudioTrack.sub]);
      expect(app.library.attempts, ['A1']);
      expect(app.backend.starts.last, const Duration(seconds: 86));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stable network change refreshes a partially unreachable catalog',
    (tester) async {
      final app = _Theater(tester);
      var network = 'wifi';
      app.library.searchFailures['A'] = SourceIssue.network;
      await app.show(sampleNetwork: () async => network);
      expect(app.library.attempts, ['B1']);
      app.library.searchFailures.clear();
      await app.nextEpisode();
      expect(app.library.attempts, ['B1', 'B2']);
      expect(app.library.queries, 1);

      network = 'cellular';
      await app.nextEpisode();
      await app.drain();
      expect(app.library.attempts, ['B1', 'B2', 'A3']);
      expect(app.library.queries, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stable network change alone does not retry rate-limited lookups',
    (tester) async {
      final app = _Theater(tester);
      var network = 'wifi';
      app.library.searchFailures['A'] = SourceIssue.limited;
      await app.show(sampleNetwork: () async => network);
      network = 'cellular';
      await app.nextEpisode();
      await app.drain();
      expect(app.library.queries, 1);
      expect(app.library.attempts, ['B1', 'B2']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stable network change on Dub releases temporary Sub failures',
    (tester) async {
      final app = _Theater(tester);
      var network = 'wifi';
      await app.show(english: true, sampleNetwork: () async => network);
      app.library.failures['A1'] = SourceIssue.network;
      await app.tap('Sub');
      expect(app.library.attempts, ['A1', 'B1']);
      app.library.failures.clear();

      // Simply changing audio must not forget the failed line.
      await app.tap('Dub');
      await app.tap('Sub');
      expect(app.library.attempts, ['A1', 'B1', 'B1']);
      expect(app.library.queries, 1);

      // Only the Dub selection observes the change of interface.
      network = 'cellular';
      await app.tap('Dub');
      await app.drain();
      expect(app.backend.opened.last, endsWith('dub.m3u8'));
      await app.tap('Sub');
      expect(app.library.attempts, ['A1', 'B1', 'B1', 'A1']);
      expect(app.library.queries, 2);
      expect(app.backend.opened.last, endsWith('A1.m3u8'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop theater and compact media setup keep sources accessible',
    (tester) async {
      final app = _Theater(tester);
      await app.show(width: 1170, height: 632, scale: 1.45);
      expect(find.text('Playback source'), findsOneWidget);
      await app.tap('Playback source');
      expect(find.byType(PlayerSourcePicker), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  const sidecars = [
    SubtitleItem(
      label: 'English',
      lang: 'en',
      url: 'https://example.org/english.vtt',
    ),
    SubtitleItem(
      label: '简体中文',
      lang: 'zh-CN',
      url: 'https://example.org/zh.vtt',
    ),
  ];

  testWidgets(
    'subscription captions respect locale without 9anime headers and late text cannot enter later screenshots',
    (tester) async {
      final app = _Theater(tester);
      app.library.sides['A1'] = sidecars;
      app.library.sides['A2'] = sidecars;
      final delayed = app.library.delayedCaption = Completer<String?>();
      await app.show(language: AppLanguage.zh);
      expect(app.library.captions.single.$1, 'A');
      expect(app.library.captions.single.$2, sidecars[1].url);
      app.library.delayedCaption = null;
      await app.nextEpisode();
      expect(app.library.captions.first.$3!.isCancelled, isTrue);
      delayed.complete('WEBVTT\n\n00:00.000 --> 00:01.000\nLate\n');
      await app.drain();
      expect(app.backend.subtitles.single.id, contains('Test caption'));
      expect(app.resolver.captions, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a new source keeps the selected caption in a reordered list', (
    tester,
  ) async {
    final app = _Theater(tester);
    app.library.sides['A1'] = sidecars;
    app.library.sides['B1'] = sidecars.reversed.toList();
    await app.show();
    expect(app.library.captions.single.$2, sidecars.first.url);
    await tester.tap(find.byType(CinemaControls).first);
    await app.drain();
    final menu = tester.widget<NouveauCinemaSubtitlePopupButton>(
      find.byType(NouveauCinemaSubtitlePopupButton, skipOffstage: false).first,
    );
    menu.onSelected(1);
    await app.drain();
    expect(app.library.captions.last.$2, sidecars.last.url);
    (await app.sources()).items[1].onPlay!();
    await app.drain();
    expect(app.library.captions.last.$1, 'B');
    expect(app.library.captions.last.$2, sidecars.last.url);
    await app.confirm();
  });

  testWidgets(
    'audio tracks use one full-width dark menu in the light player sheet',
    (tester) async {
      final app = _Theater(tester);
      await app.show(width: 320, height: 720, scale: 1.4);
      app.backend.deliver(
        const Tracks(
          audio: [
            native.AudioTrack('1', 'Original', 'ja'),
            native.AudioTrack('2', 'English Dub', 'en'),
          ],
        ),
      );
      await app.drain();
      await app.openMore();
      final menu = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Audio tracks'),
      );
      expect(menu, findsOneWidget);
      expect(Theme.of(tester.element(menu)).brightness, Brightness.dark);
      await tester.ensureVisible(menu);
      await app.drain();
      await tester.tap(menu);
      await app.drain();
      final dub = find.widgetWithText(
        CheckedPopupMenuItem<String>,
        'English Dub',
      );
      expect(Theme.of(tester.element(dub)).brightness, Brightness.dark);
      await tester.tap(dub);
      await app.drain();
      expect(app.backend.audio.single.id, '2');
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('English Dub'),
        ),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await app.drain();
      expect(
        Theme.of(tester.element(find.text('Audio tracks'))).brightness,
        Brightness.light,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'multiple embedded tracks support manual audio choice and use only text captions',
    (tester) async {
      final app = _Theater(tester);
      await app.show(width: 320, height: 720, scale: 1.4);
      app.backend.deliver(
        const Tracks(
          audio: [
            native.AudioTrack('auto', null, null),
            native.AudioTrack('1', 'Original', 'ja'),
            native.AudioTrack('2', 'English Dub', 'en'),
          ],
          subtitle: [
            SubtitleTrack('no', null, null),
            SubtitleTrack('1', 'Images', 'eng', codec: 'hdmv_pgs_subtitle'),
            SubtitleTrack('2', '日本語', 'ja'),
            SubtitleTrack('3', 'English', 'en', codec: 'webvtt'),
          ],
        ),
      );
      await app.drain();
      expect(app.backend.subtitles.last.id, '3');
      expect(app.library.captions, isEmpty);
      expect(app.resolver.captions, isEmpty);
      await app.tap('Audio tracks');
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'English Dub'),
      );
      await app.drain();
      expect(app.backend.audio.single.id, '2');
      (await app.sources()).items[1].onPlay!();
      await app.drain();
      app.backend.deliver(
        const Tracks(
          audio: [
            native.AudioTrack('5', 'English Dub', 'eng'),
            native.AudioTrack('2', 'Original', 'ja'),
          ],
        ),
      );
      await app.drain();
      expect(app.backend.audio.map((e) => e.id), ['2', '5']);
      await app.nextEpisode();
      expect(app.backend.state.track.subtitle.id, 'auto');
      expect(find.text('Audio tracks'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a matching embedded sid does not clear the cue on the first frame',
    (tester) async {
      final app = _Theater(tester);
      await app.show();
      app.backend.properties['sid'] = '1';
      app.backend.state = app.backend.state.copyWith(
        subtitle: const ['First cue', ''],
      );
      app.backend.deliver(
        const Tracks(
          subtitle: [SubtitleTrack('1', 'English', 'en', codec: 'mov_text')],
        ),
      );
      await app.drain();
      expect(app.backend.subtitles, isEmpty);
      expect(app.backend.state.subtitle.first, 'First cue');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a mismatched subject cannot borrow a same-numbered local episode',
    (tester) async {
      final app = _Theater(tester);
      app.downloads.cached = 1;
      await app.show(watchUrl: bangumiWatchUrl(43, 4301, 1));
      expect(find.text('Invalid episode.'), findsWidgets);
      expect(app.backend.opened, isEmpty);
      expect(app.library.queries, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
