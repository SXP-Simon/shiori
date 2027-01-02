import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Recognizes the supported file signatures. The preview decoder checks the
/// full image and re-encodes its pixels before the user can submit it.
String? sceneImageType(Uint8List bytes) => switch (bytes) {
  [0xff, 0xd8, 0xff, ...] => 'image/jpeg',
  [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10, ...] => 'image/png',
  [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => 'image/webp',
  _ => null,
};

enum SceneSearchIssue {
  invalidImage,
  tooLarge,
  busy,
  quota,
  limited,
  timeout,
  network,
  invalidResponse,
  unavailable,
  cancelled,
}

/// Never retain the submitted bytes, preview URLs or the raw server error.
class SceneSearchFailure implements Exception {
  const SceneSearchFailure(this.issue);
  final SceneSearchIssue issue;
}

class SceneMatch {
  const SceneMatch({
    required this.anilistId,
    required this.similarity,
    required this.from,
    required this.at,
    required this.to,
    this.episodeNumber,
    this.episodeLabel = '',
    this.malId,
    this.titleChinese = '',
    this.titleNative = '',
    this.titleEnglish = '',
    this.titleRomaji = '',
    this.synonyms = const [],
    this.synonymsChinese = const [],
    this.filename = '',
    this.imageUrl = '',
    this.isAdult = false,
  });

  final int anilistId;
  final int? malId;

  /// Only an unambiguous regular episode may be used to navigate directly.
  final int? episodeNumber;
  final String episodeLabel;
  final String titleChinese;
  final String titleNative;
  final String titleEnglish;
  final String titleRomaji;
  final List<String> synonyms;
  final List<String> synonymsChinese;
  final String filename;
  final bool isAdult;
  final double similarity;
  final Duration from;
  final Duration at;
  final Duration to;

  /// An expiring trace.moe preview, unsuitable for a permanent cover.
  final String imageUrl;

  List<String> get titles => <String>{
    titleChinese,
    titleNative,
    titleRomaji,
    titleEnglish,
    ...synonymsChinese,
    ...synonyms,
  }.where((title) => title.isNotEmpty).toList(growable: false);

  String get title =>
      titles.firstOrNull ??
      (filename.isNotEmpty ? filename : 'AniList #$anilistId');

  static SceneMatch? _parse(Object? row) {
    if (row is! Map) return null;
    final raw = row['anilist'];
    final info = raw is Map ? raw : const {};
    final id = _positiveInt(raw is Map ? raw['id'] : raw);
    final similarity = row['similarity'];
    if (id == null ||
        similarity is! num ||
        !similarity.isFinite ||
        similarity < 0 ||
        similarity > 1) {
      return null;
    }
    final from = _time(row['from'] ?? row['at']);
    final to = _time(row['to'] ?? row['at'] ?? row['from']);
    if (from == null || to == null || to < from) return null;
    final at = _time(row['at']);
    final episode = _episode(row);
    final title = info['title'] is Map ? info['title'] as Map : const {};
    final image = row['image'];
    return SceneMatch(
      anilistId: id,
      malId: _positiveInt(info['idMal']),
      titleChinese: _text(title['chinese']),
      titleNative: _text(title['native']),
      titleEnglish: _text(title['english']),
      titleRomaji: _text(title['romaji']),
      synonyms: _names(info['synonyms']),
      synonymsChinese: _names(info['synonyms_chinese']),
      filename: _text(row['filename']),
      isAdult: info['isAdult'] == true,
      episodeNumber: episode.number,
      episodeLabel: episode.label,
      from: from,
      at: at != null && at >= from && at <= to ? at : from + (to - from) ~/ 2,
      to: to,
      similarity: similarity.toDouble(),
      imageUrl: image is String && _preview.hasMatch(image) ? image : '',
    );
  }

  static final _preview = RegExp(
    r'^https://api\.trace\.moe/image/[a-zA-Z0-9_-]{1,192}$',
  );
  static String _text(Object? value) => value is String && value.length <= 512
      ? value.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').trim()
      : '';

  static List<String> _names(Object? value) => value is List
      ? List.unmodifiable(
          value.map(_text).where((v) => v.isNotEmpty).take(24).toSet(),
        )
      : const [];

  static int? _positiveInt(Object? value) =>
      value is num && value > 0 && value <= 0x7fffffff && value == value.toInt()
      ? value.toInt()
      : null;

  static Duration? _time(Object? value) =>
      value is num && value >= 0 && value <= 0x7fffffff
      ? Duration(microseconds: (value * Duration.microsecondsPerSecond).round())
      : null;

  static ({int? number, String label}) _episode(Map row) {
    // Curated fields follow the season on AniList. The filename may use
    // series-wide ordinals or name a special, combined or ambiguous episode.
    final start = _positiveInt(row['episode_start']);
    final end = _positiveInt(row['episode_end']);
    if (start != null && end != null && start <= end) {
      if (start == end) return (number: start, label: '$start');
      return (number: null, label: '$start–$end');
    }
    final raw = row['episode'];
    final legacy =
        !row.containsKey('episode_start') && !row.containsKey('episode_end');
    String display(Object? value) {
      if (value is num && value >= 0 && value <= 99999) {
        return value == value.toInt() ? value.toInt().toString() : '$value';
      }
      final text = _text(value);
      return text.length <= 32 && RegExp(r'^[\w .|+–-]+$').hasMatch(text)
          ? text
          : '';
    }

    if (raw is List && raw.length == 2) {
      final parts = raw.map(display).toList();
      if (!parts.contains('')) return (number: null, label: parts.join('–'));
    }
    return (number: legacy ? _positiveInt(raw) : null, label: display(raw));
  }
}

/// Anonymous, user-initiated searches only. No automatic second credit or retry.
/// https://soruly.github.io/trace.moe-api/#/docs
class SceneSearchClient {
  SceneSearchClient({Dio? dio}) : _ownsDio = dio == null, _dio = dio ?? Dio();

  final Dio _dio;
  final bool _ownsDio;
  CancelToken? _active;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _active?.cancel();
    if (_ownsDio) _dio.close(force: true);
  }

  Future<List<SceneMatch>> search(
    Uint8List image, {
    CancelToken? cancelToken,
    bool cutBorders = true,
  }) async {
    if (_closed || cancelToken?.isCancelled == true) {
      throw const SceneSearchFailure(SceneSearchIssue.cancelled);
    }
    if (_active != null) throw const SceneSearchFailure(SceneSearchIssue.busy);
    if (image.length > 25 * 1024 * 1024) {
      throw const SceneSearchFailure(SceneSearchIssue.tooLarge);
    }
    final type = sceneImageType(image);
    if (type == null) {
      throw const SceneSearchFailure(SceneSearchIssue.invalidImage);
    }
    final token = _active = CancelToken();
    try {
      final result = await Future.any<List<SceneMatch>?>([
        _search(image, type, cutBorders, token),
        token.whenCancel.then((_) => null),
        if (cancelToken != null) cancelToken.whenCancel.then((_) => null),
      ]).timeout(const Duration(seconds: 25));
      if (result == null || _closed || cancelToken?.isCancelled == true) {
        throw const SceneSearchFailure(SceneSearchIssue.cancelled);
      }
      return result;
    } on SceneSearchFailure {
      rethrow;
    } on TimeoutException {
      throw const SceneSearchFailure(SceneSearchIssue.timeout);
    } on DioException catch (e) {
      throw SceneSearchFailure(switch (e.type) {
        DioExceptionType.cancel => SceneSearchIssue.cancelled,
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => SceneSearchIssue.timeout,
        DioExceptionType.badResponse => _status(e.response?.statusCode),
        _ => SceneSearchIssue.network,
      });
    } catch (_) {
      throw const SceneSearchFailure(SceneSearchIssue.invalidResponse);
    } finally {
      _active = null;
      token.cancel();
    }
  }

  static SceneSearchIssue _status(int? status) => switch (status) {
    400 || 415 || 422 => SceneSearchIssue.invalidImage,
    402 => SceneSearchIssue.quota,
    413 => SceneSearchIssue.tooLarge,
    429 => SceneSearchIssue.limited,
    408 || 504 => SceneSearchIssue.timeout,
    _ => SceneSearchIssue.unavailable,
  };

  Future<List<SceneMatch>> _search(
    Uint8List bytes,
    String type,
    bool cutBorders,
    CancelToken token,
  ) async {
    final uri = Uri.https('api.trace.moe', '/search', {
      'anilistInfo': '1',
      if (cutBorders) 'cutBorders': '1',
    });
    final response = await _dio.postUri<ResponseBody>(
      uri,
      data: bytes,
      cancelToken: token,
      options: Options(
        contentType: type,
        headers: const {
          'Accept': 'application/json',
          'User-Agent': 'Shiori (https://github.com/umbrae-lab/shiori)',
        },
        connectTimeout: const Duration(seconds: 8),
        sendTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 15),
        followRedirects: false,
        maxRedirects: 0,
        responseType: ResponseType.stream,
        receiveDataWhenStatusError: false,
        // 402 may indicate either depleted quota or a concurrency limit.
        validateStatus: (status) => status == 200 || status == 402,
      ),
    );
    final status = response.statusCode;
    if (status != 200 && status != 402) {
      throw SceneSearchFailure(_status(status));
    }
    final body = response.data;
    const limit = 1024 * 1024;
    const invalid = SceneSearchFailure(SceneSearchIssue.invalidResponse);
    if (body == null ||
        response.realUri != uri ||
        response.isRedirect ||
        body.isRedirect ||
        body.redirects?.isNotEmpty == true ||
        body.statusCode != status ||
        body.contentLength > limit) {
      throw invalid;
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in body.stream) {
      if (data.length + chunk.length > limit) throw invalid;
      data.add(chunk);
    }
    final payload = jsonDecode(utf8.decode(data.takeBytes()));
    if (payload is! Map) throw invalid;
    final error = payload['error'];
    if (status == 402 || error != null && error != '') {
      final message = error is String ? error.toLowerCase() : '';
      if (message.contains('concurren') || message.contains('queue')) {
        throw const SceneSearchFailure(SceneSearchIssue.busy);
      }
      if (status == 402 || message.contains('quota')) {
        throw const SceneSearchFailure(SceneSearchIssue.quota);
      }
      throw const SceneSearchFailure(SceneSearchIssue.unavailable);
    }
    final rows = payload['result'];
    if (rows is! List) throw invalid;
    final matches = rows
        .take(50)
        .map(SceneMatch._parse)
        .whereType<SceneMatch>()
        .toList();
    if (rows.isNotEmpty && matches.isEmpty) throw invalid;
    matches.sort((a, b) => b.similarity.compareTo(a.similarity));
    return matches;
  }
}
