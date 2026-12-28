import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/models/anime_models.dart';

String subscriptionLine(SourceRoad road) => 'sub:${road.sourceId}:${road.id}';

String? subscriptionId(String? line) {
  if (line == null || !line.startsWith('sub:')) return null;
  final parts = line.split(':');
  return parts.length == 3 && parts[1].isNotEmpty ? parts[1] : null;
}

/// The 9anime parser supplies `src_<index>` when a real identifier is absent.
/// Do not pin those generated values or save an opaque URL from a page.
String? nativeLine(List<HlsStreamSource> sources, int index) {
  final value = sources[index].id.trim();
  if (!RegExp(r'^[a-zA-Z0-9_.-]{1,80}$').hasMatch(value) ||
      RegExp(r'^src_\d+$').hasMatch(value) ||
      sources.where((s) => s.id.trim() == value).length != 1) {
    return null;
  }
  return 'native_$value';
}

/// One title query, many episodes. The result cache contains the site's
/// episode pages, never resolved media. Resolve a fresh stream on each attempt.
class SeriesSources extends ChangeNotifier {
  SeriesSources({this.timeout = const Duration(seconds: 22)});

  final Duration timeout;
  final _batches = <String, SourceBatch>{};
  String? _subject;
  int? _revision;
  List<String> _titles = const [];
  CancelToken? _cancel;
  StreamSubscription<SourceBatch>? _subscription;
  Timer? _timer;
  SourceIssue? _error;

  bool get pending => _cancel != null;
  int get answered => _batches.length;
  SourceIssue? get error => _error;

  /// A title search can succeed for some sites and miss others on this
  /// network. A rate limit, challenge or missing title is not a network error.
  bool get hasConnectionFailure =>
      _connectionIssue(_error) ||
      _batches.values.any((batch) => _connectionIssue(batch.failure?.issue));

  static bool _connectionIssue(SourceIssue? issue) =>
      issue == SourceIssue.network ||
      issue == SourceIssue.offline ||
      issue == SourceIssue.timeout;

  bool waitingFor(String sourceId) =>
      pending && !_batches.containsKey(sourceId);

  Iterable<SourceBatch> get batches =>
      _batches.values.toList()
        ..sort((a, b) => a.priority.compareTo(b.priority));

  Iterable<SourceRoad> roadsFor(int episode) sync* {
    if (episode <= 0) return;
    final ids = <String>{};
    final demoted = <SourceRoad>[];
    for (final batch in batches) {
      for (final road in batch.roads) {
        if (road.sourceId == batch.sourceId &&
            road.episodes[episode]?.trim().isNotEmpty == true &&
            ids.add(subscriptionLine(road))) {
          if (road.demoted) {
            demoted.add(road);
          } else {
            yield road;
          }
        }
      }
    }
    if (demoted.length > 1) {
      final indexed = demoted.indexed.toList()
        ..sort((a, b) {
          final ta = a.$2.tier ?? 6;
          final tb = b.$2.tier ?? 6;
          final cmp = ta.compareTo(tb);
          return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
        });
      for (final item in indexed) {
        yield item.$2;
      }
    } else {
      yield* demoted;
    }
  }

  /// Returns false when reusing an existing search for the same title.
  bool search({
    required String subject,
    required List<String> titles,
    required int revision,
    required Stream<SourceBatch> Function(CancelToken token) fetch,
  }) {
    if (_subject == subject &&
        _revision == revision &&
        listEquals(_titles, titles)) {
      return false;
    }
    clear();
    _subject = subject;
    _revision = revision;
    _titles = List.unmodifiable(titles);
    final token = _cancel = CancelToken();
    void finish([SourceIssue? issue]) {
      if (_cancel != token) return;
      _error = issue;
      _stop();
      notifyListeners();
    }

    _timer = Timer(timeout, () => finish(SourceIssue.timeout));
    // Defer even a synchronous fetch failure so callers can first prepare
    // their other providers (e.g. 9anime) for this selection round.
    scheduleMicrotask(() {
      if (_cancel != token) return;
      try {
        _subscription = fetch(token).listen(
          (batch) {
            if (_cancel != token) return;
            _batches[batch.sourceId] = batch;
            notifyListeners();
          },
          onError: (Object error) => finish(
            error is SourceFailure ? error.issue : SourceIssue.network,
          ),
          onDone: finish,
        );
      } catch (error) {
        finish(error is SourceFailure ? error.issue : SourceIssue.network);
      }
    });
    return true;
  }

  void _stop() {
    final token = _cancel;
    _cancel = null;
    _timer?.cancel();
    _timer = null;
    token?.cancel();
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  void clear() {
    _stop();
    _error = null;
    _subject = null;
    _batches.clear();
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }
}
