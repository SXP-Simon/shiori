import 'dart:convert';

import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/models/anime_models.dart';

enum DownloadStatus {
  queued,
  resolving,
  downloading,
  completed,
  failed,
  canceled,
  paused,
}

class CachedSubtitle {
  const CachedSubtitle({
    required this.label,
    required this.lang,
    required this.localPath,
  });

  final String label;
  final String lang;
  final String localPath;

  Map<String, dynamic> toJson() => {
    'label': label,
    'lang': lang,
    'localPath': localPath,
  };

  factory CachedSubtitle.fromJson(Map<String, dynamic> json) => CachedSubtitle(
    label: (json['label'] ?? '').toString(),
    lang: (json['lang'] ?? '').toString(),
    localPath: (json['localPath'] ?? '').toString(),
  );
}

class DownloadTaskRecord {
  const DownloadTaskRecord({
    required this.id,
    required this.animeSlug,
    required this.infoUrl,
    required this.enTitle,
    required this.jpTitle,
    this.sourceAliases = const [],
    required this.posterUrl,
    this.backdropUrl = '',
    required this.episodeNumber,
    required this.episodeTitle,
    required this.watchUrl,
    required this.audio,
    required this.status,
    this.fromSubscription = false,
    this.progress = 0,
    this.downloadedSegments = 0,
    this.totalSegments = 0,
    this.bytesDownloaded = 0,
    this.localDirPath = '',
    this.localPlaylistPath = '',
    this.subtitles = const [],
    this.errorMessage = '',
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  static String taskId(String slug, int episodeNumber, AudioTrack audio) =>
      '${slug.trim()}|$episodeNumber|${audio.name}';

  final String id;
  final String animeSlug;
  final String infoUrl;
  final String enTitle;
  final String jpTitle;

  /// The same ordered, public title variants used for automatic playback.
  /// Older downloads have only the two display titles.
  final List<String> sourceAliases;
  final String posterUrl;
  final String backdropUrl;
  final int episodeNumber;
  final String episodeTitle;
  final String watchUrl;
  final AudioTrack audio;
  final DownloadStatus status;

  /// Keep in-stream track selection available for subscription downloads in
  /// either catalogue, even when the site has since been removed.
  final bool fromSubscription;
  final double progress;
  final int downloadedSegments;
  final int totalSegments;
  final int bytesDownloaded;
  final String localDirPath;
  final String localPlaylistPath;
  final List<CachedSubtitle> subtitles;
  final String errorMessage;
  final int createdAtMs;
  final int updatedAtMs;

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.resolving ||
      status == DownloadStatus.downloading;

  bool get isPaused => status == DownloadStatus.paused;

  bool get isCompleted =>
      status == DownloadStatus.completed && localPlaylistPath.isNotEmpty;

  bool matchesWatchUrl(String? url) => compatibleEpisodeUrls(watchUrl, url);

  String titleFor(TitleLanguage lang) =>
      lang == TitleLanguage.jp && jpTitle.isNotEmpty ? jpTitle : enTitle;

  String get formattedSize {
    if (bytesDownloaded <= 0) return '0 MB';
    final mb = bytesDownloaded / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }

  DownloadTaskRecord copyWith({
    DownloadStatus? status,
    bool? fromSubscription,
    double? progress,
    int? downloadedSegments,
    int? totalSegments,
    int? bytesDownloaded,
    String? localDirPath,
    String? localPlaylistPath,
    List<CachedSubtitle>? subtitles,
    String? errorMessage,
    int? updatedAtMs,
  }) => DownloadTaskRecord(
    id: id,
    animeSlug: animeSlug,
    infoUrl: infoUrl,
    enTitle: enTitle,
    jpTitle: jpTitle,
    sourceAliases: sourceAliases,
    posterUrl: posterUrl,
    backdropUrl: backdropUrl,
    episodeNumber: episodeNumber,
    episodeTitle: episodeTitle,
    watchUrl: watchUrl,
    audio: audio,
    status: status ?? this.status,
    fromSubscription: fromSubscription ?? this.fromSubscription,
    progress: progress ?? this.progress,
    downloadedSegments: downloadedSegments ?? this.downloadedSegments,
    totalSegments: totalSegments ?? this.totalSegments,
    bytesDownloaded: bytesDownloaded ?? this.bytesDownloaded,
    localDirPath: localDirPath ?? this.localDirPath,
    localPlaylistPath: localPlaylistPath ?? this.localPlaylistPath,
    subtitles: subtitles ?? this.subtitles,
    errorMessage: errorMessage ?? this.errorMessage,
    createdAtMs: createdAtMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'animeSlug': animeSlug,
    'infoUrl': infoUrl,
    'enTitle': enTitle,
    'jpTitle': jpTitle,
    if (sourceAliases.isNotEmpty) 'sourceAliases': sourceAliases,
    'posterUrl': posterUrl,
    'backdropUrl': backdropUrl,
    'episodeNumber': episodeNumber,
    'episodeTitle': episodeTitle,
    'watchUrl': watchUrl,
    'audio': audio.name,
    'status': status.name,
    if (fromSubscription) 'fromSubscription': true,
    'progress': progress,
    'downloadedSegments': downloadedSegments,
    'totalSegments': totalSegments,
    'bytesDownloaded': bytesDownloaded,
    'localDirPath': localDirPath,
    'localPlaylistPath': localPlaylistPath,
    'subtitles': subtitles.map((e) => e.toJson()).toList(),
    'errorMessage': errorMessage,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  factory DownloadTaskRecord.fromJson(Map<String, dynamic> json) {
    final rawStatus = (json['status'] ?? 'failed').toString();
    final parsedStatus = DownloadStatus.values.firstWhere(
      (s) => s.name == rawStatus,
      orElse: () => DownloadStatus.failed,
    );
    final rawSubs = json['subtitles'];
    final aliases = json['sourceAliases'];
    final subs = rawSubs is List
        ? rawSubs
              .whereType<Map>()
              .map((e) => CachedSubtitle.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : const <CachedSubtitle>[];

    return DownloadTaskRecord(
      id: (json['id'] ?? '').toString(),
      animeSlug: (json['animeSlug'] ?? '').toString(),
      infoUrl: (json['infoUrl'] ?? '').toString(),
      enTitle: (json['enTitle'] ?? '').toString(),
      jpTitle: (json['jpTitle'] ?? '').toString(),
      sourceAliases: aliases is List
          ? List.unmodifiable(aliases.whereType<String>().take(5))
          : const [],
      posterUrl: (json['posterUrl'] ?? '').toString(),
      backdropUrl: (json['backdropUrl'] ?? '').toString(),
      episodeNumber: (json['episodeNumber'] is int)
          ? json['episodeNumber'] as int
          : int.tryParse('${json['episodeNumber'] ?? 1}') ?? 1,
      episodeTitle: (json['episodeTitle'] ?? '').toString(),
      watchUrl: (json['watchUrl'] ?? '').toString(),
      audio: json['audio'] == 'dub' ? AudioTrack.dub : AudioTrack.sub,
      status: parsedStatus,
      fromSubscription: json['fromSubscription'] == true,
      progress: (json['progress'] is num)
          ? (json['progress'] as num).toDouble()
          : 0,
      downloadedSegments: (json['downloadedSegments'] is int)
          ? json['downloadedSegments'] as int
          : 0,
      totalSegments: (json['totalSegments'] is int)
          ? json['totalSegments'] as int
          : 0,
      bytesDownloaded: (json['bytesDownloaded'] is int)
          ? json['bytesDownloaded'] as int
          : 0,
      localDirPath: (json['localDirPath'] ?? '').toString(),
      localPlaylistPath: (json['localPlaylistPath'] ?? '').toString(),
      subtitles: subs,
      errorMessage: (json['errorMessage'] ?? '').toString(),
      createdAtMs: (json['createdAtMs'] is int)
          ? json['createdAtMs'] as int
          : 0,
      updatedAtMs: (json['updatedAtMs'] is int)
          ? json['updatedAtMs'] as int
          : 0,
    );
  }

  static String encodeList(List<DownloadTaskRecord> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList());
}
