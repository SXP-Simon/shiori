import 'package:flutter/foundation.dart' show listEquals;
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/localized_error.dart';

BangumiJson _compact(BangumiEntry entry) {
  final s = entry.subject;
  return {
    ...entry.toJson(),
    'subject': {
      'id': s.id,
      'type': s.type,
      'name': s.name,
      'name_cn': s.nameCn,
      'image': s.coverUrl,
      'date': s.date,
      'eps': s.eps,
      'total_episodes': s.totalEpisodes,
      if (s.volumes > 0) 'volumes': s.volumes,
      'score': s.score,
      'rank': s.rank,
      'platform': s.platform,
      if (s.aliases.isNotEmpty) 'aliases': s.aliases.take(8).toList(),
    },
  };
}

BangumiJson _fields(BangumiEntry e) => {
  'type': e.status.code,
  'private': e.isPrivate,
  'rate': e.rate,
  'tags': e.tags,
  'comment': e.comment,
  if (e.subject.type == 1) 'ep_status': e.progress,
  if (e.subject.type == 1) 'vol_status': e.volStatus,
};
bool _equal(Object? a, Object? b) =>
    a == b || a is List && b is List && listEquals(a, b);

bool _remoteHasField(BangumiEntry remote, String key) => switch (key) {
  'ep_status' => remote.hasEpStatus,
  'vol_status' => remote.hasVolStatus,
  _ => true,
};

bool sameBangumiFields(BangumiEntry? a, BangumiEntry? b) {
  if (a == null || b == null) return a == b;
  final book = a.subject.type == 1 || b.subject.type == 1;
  return a.subjectId == b.subjectId &&
      a.status == b.status &&
      a.isPrivate == b.isPrivate &&
      a.rate == b.rate &&
      a.comment == b.comment &&
      listEquals(a.tags, b.tags) &&
      (!book || (a.progress == b.progress && a.volStatus == b.volStatus));
}

/// v0 compares runes, rather than UTF-16 code units. Validate only edited
/// fields so older entries with legacy tags can still change status.
void validateBangumiEntry(BangumiEntry entry, {BangumiEntry? previous}) {
  if (entry.subjectId <= 0 ||
      entry.rate < 0 ||
      entry.rate > 10 ||
      entry.status == BangumiStatus.wish && entry.rate != 0) {
    throw LocalizedArgumentError('收藏状态或评分无效', 'Check your status and rating.');
  }
  if (entry.subject.type == 1 &&
      (entry.progress < 0 ||
          entry.progress > 0x7fffffff ||
          entry.volStatus < 0 ||
          entry.volStatus > 0x7fffffff)) {
    throw LocalizedArgumentError(
      '阅读进度须为非负整数',
      'Reading progress must be a non-negative whole number.',
    );
  }
  if (entry.comment != previous?.comment &&
      (entry.comment.runes.length > 380 ||
          RegExp(
            r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u200B\uFEFF]',
          ).hasMatch(entry.comment))) {
    throw LocalizedArgumentError(
      '短评最多 380 字，不能包含不可见字符',
      'Use up to 380 characters and remove invisible characters.',
    );
  }
  if (!listEquals(entry.tags, previous?.tags) &&
      (entry.tags.length > 10 ||
          entry.tags.any(
            (v) =>
                v.runes.length < 2 ||
                RegExp(r'''[\s\x00-\x1F\x7F<>"'\\\u200B\uFEFF]''').hasMatch(v),
          ))) {
    throw LocalizedArgumentError(
      '最多 10 个标签，每个至少两字，不含空格、引号或尖括号',
      'Use up to 10 tags with at least two characters each. Avoid spaces, quotes and angle brackets.',
    );
  }
}

/// The baseline is captured before the first edit and survives restarts.
/// Episode changes refer to Bangumi IDs, not ordinals or playback URLs.
class BangumiPending {
  BangumiPending(
    this.before, [
    this.episodes = const {},
    this.submitted = const {},
  ]);

  final BangumiEntry? before;
  final Map<int, BangumiEpisodeState?> episodes;
  // A timeout can mean that the server saved the previous draft. Retain only
  // the field names, so reverting to the baseline still counts as an edit
  // without keeping another copy of a comment the viewer just erased.
  final Set<String> submitted;

  BangumiPending editEpisodes(Map<int, BangumiEpisodeState?> next) =>
      BangumiPending(before, {...next, ...episodes}, submitted);

  BangumiPending submitting(Iterable<String> keys) =>
      BangumiPending(before, episodes, {...submitted, ...keys});

  BangumiJson toJson() => {
    if (before != null) 'before': _compact(before!),
    'episodes': episodes.map((k, v) => MapEntry('$k', v?.code)),
    if (submitted.isNotEmpty) 'submitted': submitted.toList(),
  };
  factory BangumiPending.fromJson(BangumiJson json) => BangumiPending(
    json['before'] == null
        ? null
        : BangumiEntry.fromJson(json['before'] as BangumiJson),
    (json['episodes'] as BangumiJson).map(
      (k, v) => MapEntry(
        int.parse(k),
        v == null ? null : BangumiEpisodeState.parse(v)!,
      ),
    ),
    (json['submitted'] as List?)?.cast<String>().toSet() ?? const {},
  );

  // Never send ep_status for animation. Bangumi computes it when it accepts
  // the individual episode IDs on the separate episode-collection endpoint.
  BangumiJson edits(BangumiEntry desired) {
    final values = _fields(desired);
    if (before != null) {
      final old = _fields(before!);
      values.removeWhere((k, v) => !submitted.contains(k) && _equal(v, old[k]));
    }
    return values;
  }

  /// Apply only this draft's intentional field edits to a newer server row.
  /// For example, changing the rating twice while a request is in flight
  /// must not undo a comment edited on another device.
  BangumiEntry merge(BangumiEntry draft, BangumiEntry? remote) {
    if (remote == null) return draft;
    final changes = edits(draft);
    final isBook = draft.subject.type == 1 && remote.subject.type == 1;
    final status =
        changes.containsKey('type') ||
            changes.containsKey('rate') &&
                draft.rate > 0 &&
                remote.status == BangumiStatus.wish
        ? draft.status
        : remote.status;
    return draft.copyWith(
      status: status,
      rate: status == BangumiStatus.wish
          ? 0
          : changes.containsKey('rate')
          ? draft.rate
          : remote.rate,
      comment: changes.containsKey('comment') ? draft.comment : remote.comment,
      tags: changes.containsKey('tags') ? draft.tags : remote.tags,
      isPrivate: changes.containsKey('private') || draft.isPrivate
          ? draft.isPrivate
          : remote.isPrivate,
      progress: isBook
          ? (changes.containsKey('ep_status') || !remote.hasEpStatus
                ? draft.progress
                : remote.progress)
          : (episodes.isNotEmpty ? draft.progress : remote.progress),
      volStatus: isBook
          ? (changes.containsKey('vol_status') || !remote.hasVolStatus
                ? draft.volStatus
                : remote.volStatus)
          : remote.volStatus,
    );
  }

  bool conflicts(
    BangumiEntry desired,
    BangumiEntry? remote,
    Map<int, BangumiEpisodeState> localStates,
    Map<int, BangumiEpisodeState> remoteStates,
  ) {
    if (remote == null) return before != null;
    final old = before == null ? const <String, dynamic>{} : _fields(before!);
    final server = _fields(remote);
    if ((before?.isPrivate ?? false) &&
        !remote.isPrivate &&
        desired.isPrivate) {
      return true;
    }
    final changed = edits(desired);
    // An unseen status change to "wish" would silently clear a new rating.
    if (changed.containsKey('rate') &&
        desired.rate > 0 &&
        remote.status == BangumiStatus.wish &&
        before?.status != remote.status) {
      return true;
    }
    if (changed.containsKey('type') &&
        desired.status == BangumiStatus.wish &&
        remote.rate > 0 &&
        before?.rate != remote.rate) {
      return true;
    }
    for (final change in changed.entries) {
      if (!_remoteHasField(remote, change.key)) continue;
      final existing = server[change.key];
      if (!_equal(existing, old[change.key]) &&
          !_equal(existing, change.value)) {
        return true;
      }
    }
    for (final item in episodes.entries) {
      final now = remoteStates[item.key] ?? BangumiEpisodeState.none;
      if (now != (item.value ?? BangumiEpisodeState.none) &&
          now != localStates[item.key]) {
        return true;
      }
    }
    return false;
  }

  BangumiJson unsent(BangumiEntry desired, BangumiEntry? remote) {
    final changes = edits(desired);
    if (remote != null) {
      final same = _fields(remote);
      changes.removeWhere(
        (k, v) => _remoteHasField(remote, k) && _equal(v, same[k]),
      );
    }
    return changes;
  }
}

class BangumiShelf {
  BangumiShelf();
  final entries = <int, BangumiEntry>{};
  final episodes = <int, Map<int, BangumiEpisodeState>>{};
  final pending = <int, BangumiPending>{};
  // Library pages only contain aggregate progress. A later manual sync can
  // refresh changed episode lists even if a read-only page arrived first.
  final staleEpisodes = <int>{};
  int syncedAt = 0;

  factory BangumiShelf.restore(BangumiJson? json) {
    final shelf = BangumiShelf();
    if (json == null) return shelf;
    shelf.syncedAt = json['syncedAt'] as int? ?? 0;
    for (final row in json['entries'] as List) {
      final entry = BangumiEntry.fromJson(row as BangumiJson);
      shelf.entries[entry.subjectId] = entry;
    }
    for (final row in (json['episodes'] as BangumiJson).entries) {
      final id = int.parse(row.key);
      if (!shelf.entries.containsKey(id)) continue;
      shelf.episodes[id] = (row.value as BangumiJson).map(
        (k, v) => MapEntry(int.parse(k), BangumiEpisodeState.parse(v)!),
      );
    }
    for (final id in (json['staleEpisodes'] as List? ?? const []).cast<int>()) {
      if (shelf.entries[id]?.subject.type == 2) shelf.staleEpisodes.add(id);
    }
    for (final row in (json['pending'] as BangumiJson).entries) {
      final id = int.parse(row.key);
      final change = BangumiPending.fromJson(row.value as BangumiJson);
      if (!shelf.entries.containsKey(id) ||
          (change.before?.subjectId ?? id) != id) {
        throw const FormatException('Invalid Bangumi outbox');
      }
      shelf.pending[id] = change;
    }
    return shelf;
  }

  // Rows and episode maps are replaced, never edited in place.
  BangumiShelf copy() => BangumiShelf()
    ..entries.addAll(entries)
    ..episodes.addAll(episodes)
    ..staleEpisodes.addAll(staleEpisodes)
    ..pending.addAll(pending)
    ..syncedAt = syncedAt;
  BangumiJson toJson() => {
    'entries': entries.values.map(_compact).toList(),
    'episodes': episodes.map(
      (k, v) => MapEntry('$k', v.map((id, s) => MapEntry('$id', s.code))),
    ),
    if (staleEpisodes.isNotEmpty) 'staleEpisodes': staleEpisodes.toList(),
    'pending': pending.map((k, v) => MapEntry('$k', v.toJson())),
    'syncedAt': syncedAt,
  };

  void remove(int subjectId) {
    entries.remove(subjectId);
    pending.remove(subjectId);
    episodes.remove(subjectId);
    staleEpisodes.remove(subjectId);
  }

  void replaceEpisodes(int subjectId, Map<int, BangumiEpisodeState> states) {
    episodes[subjectId] = states;
    staleEpisodes.remove(subjectId);
  }

  void put(BangumiEntry entry, {required bool enqueue}) {
    final id = entry.subjectId;
    if (enqueue) {
      final prior = pending[id] ?? BangumiPending(entries[id]);
      pending[id] = BangumiPending(
        prior.before,
        prior.episodes,
        prior.submitted,
      );
    }
    entries[id] = entry;
  }

  void mark(
    BangumiSubject subject,
    List<BangumiEpisode> selected,
    BangumiEpisodeState state, {
    required bool enqueue,
    required int now,
  }) {
    final id = subject.id;
    final item = entries[id] ?? BangumiEntry(subject: subject, isPrivate: true);
    final updated = {...?episodes[id]};
    final changed = <int, BangumiEpisodeState?>{};
    int count = item.progress;
    final job = pending[id];
    final baseline = job == null ? entries[id] : job.before;
    for (final episode in selected) {
      final before = updated[episode.id];
      if (before == state ||
          !enqueue && before == null && state == BangumiEpisodeState.none) {
        continue;
      }
      changed[episode.id] = before;
      updated[episode.id] = state;
      // The aggregate from a list page does not identify specific episodes.
      // Keep it unchanged until v0 confirms marks that were not loaded yet.
      final known = job?.episodes.containsKey(episode.id) == true
          ? job!.episodes[episode.id] != null
          : before != null;
      if (episode.isMain &&
          (!enqueue || known || (baseline?.progress ?? 0) == 0)) {
        if (before == BangumiEpisodeState.watched && count > 0) count--;
        if (state == BangumiEpisodeState.watched) count++;
      }
    }
    if (changed.isEmpty) return;
    if (enqueue) {
      pending[id] = (pending[id] ?? BangumiPending(entries[id])).editEpisodes(
        changed,
      );
    }
    episodes[id] = updated;
    entries[id] = item.copyWith(progress: count, updatedAt: now);
  }
}
