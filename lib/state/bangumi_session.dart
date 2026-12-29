import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/data/bangumi/bangumi_shelf.dart';
import 'package:shiori/data/bangumi/bangumi_store.dart';
import 'package:shiori/l10n/localized_error.dart';

export 'package:shiori/data/bangumi/bangumi_client.dart';

typedef BangumiComparison = ({
  BangumiEntry? remote,
  Map<int, BangumiEpisodeState> localStates,
  Map<int, BangumiEpisodeState> remoteStates,
});

LocalizedStateError _entryChanged() => LocalizedStateError(
  '收藏有新修改，请重新核对',
  'The collection changed. Review it again.',
);

class BangumiIndexUnconfirmed extends LocalizedStateError {
  BangumiIndexUnconfirmed()
    : super(
        '尚未确认上次目录操作的结果。不会自动重试，请先在 Bangumi 核对。',
        'The previous index change is unconfirmed. Check Bangumi first. It will not be submitted again automatically.',
      );
}

/// A separate offline shelf for guests and for each numeric Bangumi ID.
/// Only short local transactions are serialized. Slow requests must not block
/// saving the next episode, and an older response may never replace that edit.
class BangumiSession extends ChangeNotifier {
  BangumiSession({BangumiClient? client, BangumiStore? store})
    : client = client ?? BangumiClient(),
      _store = store ?? BangumiStore() {
    this.client.onUnauthorized = _expire;
  }
  final BangumiClient client;
  final BangumiStore _store;
  BangumiAccount? _account;
  BangumiShelf _shelf = BangumiShelf();
  final _entriesByType = <int, List<BangumiEntry>>{};
  int _collectionRevision = 0;
  int get collectionRevision => _collectionRevision;
  Future<void>? _tail;
  Future<void>? _synchronizing, _checking;
  (int, bool)? _reading;
  final _details = <(int, bool), Future<void>>{};
  final _conflicts = <int>{};
  final _favorites = <(bool, int)>{};
  final _indexWriters = <int>{};
  final _uncertainIndexes = <(int, String)>{};
  int _indexVersion = 0;
  int get indexVersion => _indexVersion;
  final _savedIndexes = <int, bool>{};
  bool? indexSaved(int id) => _savedIndexes[id];
  final _pages = <int, ({int? next, Map<int, BangumiEntry> missing})>{};
  Map<int, BangumiEpisodeState>? _episodeLookup;
  Timer? _retry;
  int _attempt = 0, _epoch = 0, _login = 0;
  bool _verified = false, _shelfLocked = false;
  bool _expired = false, _unavailable = false, _automatic = true;
  bool _disposed = false, _importing = false, _again = false;
  LocalizedStateError? _error;

  int get epoch => _epoch;
  BangumiUser? get viewer => _account?.user;
  bool get authenticated => _account != null && !_expired;
  bool get authorizationExpired => _expired;
  bool get storageUnavailable => _unavailable;
  bool get autoSync => _automatic;
  bool get syncing => _synchronizing != null || _importing;
  bool get hasMore => hasMoreFor(2);
  bool get loaded => loadedFor(2);
  bool get hasEntries => _shelf.entries.isNotEmpty;
  bool hasMoreFor(int type) =>
      authenticated &&
      (!_pages.containsKey(type) || _pages[type]!.next != null);
  bool loadedFor(int type) => viewer == null || _pages.containsKey(type);
  // Reuse this shelf's sort order but give callers an independent list.
  List<BangumiEntry> entriesFor(int type) => List.of(
    _entriesByType[type] ??= _newestFirst(
      _shelf.entries.values.where((item) => item.subject.type == type),
    ),
  );
  int get pendingCount => _shelf.pending.length;
  Set<int> get conflicts => Set.unmodifiable(_conflicts);
  LocalizedStateError? get lastError => _error;
  DateTime? get lastSyncedAt => _shelf.syncedAt == 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_shelf.syncedAt * 1000);
  List<BangumiEntry> get entries => _newestFirst(_shelf.entries.values);

  List<BangumiEntry> get pendingEntries {
    if (_shelf.pending.isEmpty) return [];
    if (pendingCount == 1) return [?entry(_shelf.pending.keys.single)];
    if (pendingCount == _shelf.entries.length) return entries;
    // Same-second changes follow shelf order even if queued in reverse.
    return _newestFirst(
      _shelf.entries.values.where((item) => pending(item.subjectId)),
    );
  }

  List<BangumiEntry> _newestFirst(Iterable<BangumiEntry> rows) {
    final result = rows.toList();
    // Keep shelf order within a second. Skip the merge buffer for ordered pages.
    for (var i = 1; i < result.length; i++) {
      if (result[i].updatedAt <= result[i - 1].updatedAt) continue;
      mergeSort(result, compare: (a, b) => b.updatedAt.compareTo(a.updatedAt));
      break;
    }
    return result;
  }

  BangumiEntry? entry(int id) => _shelf.entries[id];
  bool pending(int id) => _shelf.pending.containsKey(id);

  /// An empty episode map and a map that has never been fetched differ.
  /// The server's aggregate counter may also include specials or dropped episodes.
  bool hasEpisodeHistory(int id) =>
      viewer == null ||
      (_shelf.episodes.containsKey(id) && !_shelf.staleEpisodes.contains(id));

  BangumiEpisodeState episodeState(int episodeId) {
    _episodeLookup ??= {for (final states in _shelf.episodes.values) ...states};
    return _episodeLookup![episodeId] ?? BangumiEpisodeState.none;
  }

  int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  bool _current(int ticket) => !_disposed && ticket == _epoch;
  bool _enabled(int ticket, bool manual) =>
      _current(ticket) && authenticated && (manual || autoSync);
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  LocalizedStateError _message(Object e) => e is LocalizedStateError
      ? e
      : LocalizedStateError(
          '无法同步 Bangumi，记录已保留在本机',
          'Could not sync Bangumi. Changes are still on this device.',
        );

  Future<T> _serial<T>(Future<T> Function() action) {
    // Start a new chain in the caller's zone. Constructing the controller
    // should not schedule work before the first storage transaction.
    final result = (_tail ?? Future<void>.value()).then((_) => action());
    final next = result.then<void>((_) {}, onError: (Object _) {});
    _tail = next;
    return result.whenComplete(() {
      if (identical(_tail, next)) _tail = null;
    });
  }

  Future<void> _commit(int ticket, bool Function(BangumiShelf) edit) =>
      _serial(() async {
        if (!_current(ticket)) return;
        if (_shelfLocked) {
          throw LocalizedStateError(
            '暂时无法读取本机收藏，请重新打开应用后重试',
            'Could not read local collections. Reopen the app and try again.',
          );
        }
        final next = _shelf.copy();
        if (!edit(next)) return;
        await _store.save(viewer?.id, next.toJson());
        if (!_current(ticket)) return;
        _replaceShelf(next);
        _changed();
      });

  void _expire() {
    if (_disposed || _account == null || _expired) return;
    _expired = true;
    _verified = false;
    client.bind(null, '');
    _retry?.cancel();
    _changed();
  }

  void _replaceShelf(BangumiShelf next) {
    _shelf = next;
    _collectionRevision++;
    _entriesByType.clear();
    _episodeLookup = null;
  }

  void _activate(
    BangumiAccount? account,
    BangumiShelf shelf, {
    bool verified = false,
    bool locked = false,
  }) {
    _epoch++;
    _account = account;
    _replaceShelf(shelf);
    client.bind(account?.user, account?.token ?? '');
    _retry?.cancel();
    _attempt = 0;
    _synchronizing = null;
    _checking = null;
    _reading = null;
    _again = false;
    _expired = false;
    _verified = verified;
    _shelfLocked = locked;
    _importing = false;
    _unavailable = locked;
    _details.clear();
    _conflicts.clear();
    _favorites.clear();
    _savedIndexes.clear();
    _pages.clear();
    _error = null;
    _changed();
  }

  Future<void> bootstrap({bool fetchRemote = true}) async {
    final request = ++_login;
    await _serial(() async {
      BangumiAccount? account;
      bool inaccessible = false;
      try {
        _automatic = await _store.automatic();
        account = await _store.restore();
      } catch (_) {
        inaccessible = true;
      }
      BangumiShelf shelf;
      bool locked = false;
      try {
        shelf = BangumiShelf.restore(await _store.read(account?.user.id));
      } catch (_) {
        // A damaged account shelf is not an empty guest library. Preserve
        // both stores and prevent an unreadable guest shelf being replaced.
        inaccessible = true;
        account = null;
        try {
          shelf = BangumiShelf.restore(await _store.read(null));
        } catch (_) {
          locked = true;
          shelf = BangumiShelf();
        }
      }
      if (_disposed || request != _login) return;
      _activate(account, shelf, locked: locked);
      if (inaccessible) {
        _unavailable = true;
        _changed();
      }
    });
    if (fetchRemote && request == _login) unawaited(syncIfNeeded());
  }

  Future<void> login(String value, {bool Function()? isActive}) async {
    final token = value.trim();
    if (!validBangumiToken(token)) {
      throw LocalizedArgumentError(
        '请输入个人令牌，不要粘贴链接或密码',
        'Paste your personal token, not a link or password.',
      );
    }
    final request = ++_login;
    final user = await client.me(verifying: token);
    final account = BangumiAccount(user, token);
    bool active() =>
        !_disposed && request == _login && isActive?.call() != false;
    final connected = await _serial(() async {
      if (!active()) return false;
      final shelf = BangumiShelf.restore(await _store.read(user.id));
      if (!active() || !await _store.setAccount(account, active: active)) {
        return false;
      }
      if (_disposed) return false;
      _activate(account, shelf, verified: true);
      return true;
    });
    if (connected && request == _login) unawaited(syncIfNeeded());
  }

  Future<void> logout({bool forget = false}) async {
    ++_login;
    await _serial(() async {
      if (_disposed) return;
      final owner = viewer?.id;
      BangumiShelf? guest;
      try {
        guest = BangumiShelf.restore(await _store.read(null));
      } catch (_) {
        // The user must be able to disconnect even if guest data is damaged.
      }
      await _store.setAccount(null);
      if (!_disposed) {
        _activate(null, guest ?? BangumiShelf(), locked: guest == null);
      }
      if (forget && owner != null) {
        await _store.clear(owner);
        _uncertainIndexes.removeWhere((m) => m.$1 == owner);
      }
    });
  }

  Future<void> setAutoSync(bool value) async {
    await _serial(() async {
      await _store.setAutomatic(value);
      if (_disposed) return;
      _automatic = value;
      _retry?.cancel();
      _changed();
    });
    if (value) unawaited(syncIfNeeded());
  }

  /// Safe to call when resuming the app. Guest records never need a network.
  Future<void> syncIfNeeded() async {
    if (!_enabled(epoch, false)) return;
    final last = lastSyncedAt;
    if (last != null &&
        loaded &&
        pendingCount == 0 &&
        DateTime.now().difference(last) < const Duration(minutes: 5)) {
      return;
    }
    await _sync(manual: false, load: true);
  }

  Future<void> refresh({int type = 2}) =>
      _sync(manual: true, load: true, type: type);
  Future<void> loadCollection(int type) =>
      _sync(manual: true, load: true, type: type, readOnly: true);
  Future<void> loadMore({int type = 2}) => hasMoreFor(type)
      ? _sync(manual: true, load: true, next: true, type: type, readOnly: true)
      : Future.value();

  Future<void> _sync({
    required bool manual,
    bool load = false,
    bool next = false,
    int type = 2,
    bool readOnly = false,
    int? only,
  }) {
    final ticket = _epoch;
    if (!_enabled(ticket, manual) || next && !hasMoreFor(type)) {
      return Future.value();
    }
    final current = _synchronizing;
    if (current != null) {
      if (readOnly && _reading == (type, next)) return current;
      if (manual) {
        return current.then((_) async {
          if (_current(ticket)) {
            await _sync(
              manual: true,
              load: load,
              next: next,
              only: only,
              type: type,
              readOnly: readOnly,
            );
          }
        });
      }
      if (!load) _again = true;
      return current;
    }
    // Only a full upload replaces the scheduled retry for the entire queue.
    if (!readOnly && only == null) _retry?.cancel();
    _error = null;
    _reading = load ? (type, next) : null;
    final future = _run(ticket, manual, load, next, only, type, readOnly)
        .whenComplete(() {
          if (!_current(ticket)) return;
          _synchronizing = null;
          _reading = null;
          _changed();
          if (_again) {
            _again = false;
            if (_retry?.isActive != true) unawaited(_sync(manual: false));
          }
        });
    _synchronizing = future;
    _changed();
    return future;
  }

  // Validate restored credentials against the immutable numeric user ID.
  // The profile and collection endpoints use the mutable username.
  Future<void> _ensureOwner(int ticket, {bool renew = false}) {
    if (!_current(ticket) || !authenticated) return Future.value();
    final current = _checking;
    if (current != null) return current;
    if (_verified && !renew) return Future.value();
    return _checking = _confirmOwner(ticket).whenComplete(() {
      if (_current(ticket)) _checking = null;
    });
  }

  Future<void> _confirmOwner(int ticket) async {
    final live = await client.me();
    if (!_current(ticket) || !authenticated) return;
    if (live.id != viewer?.id) {
      _expire();
      return;
    }
    if (live.username != viewer?.username ||
        live.nickname != viewer?.nickname ||
        live.avatarUrl != viewer?.avatarUrl ||
        live.sign != viewer?.sign) {
      await _serial(() async {
        if (!_current(ticket) || !authenticated) return;
        final account = BangumiAccount(live, _account!.token);
        await _store.setAccount(account);
        if (!_current(ticket) || !authenticated) return;
        if (live.username != viewer?.username) client.bind(live, account.token);
        _account = account;
        _changed();
      });
    }
    if (_current(ticket) && authenticated) _verified = true;
  }

  Future<void> _run(
    int ticket,
    bool manual,
    bool load,
    bool next,
    int? only,
    int type,
    bool readOnly,
  ) async {
    try {
      await _ensureOwner(ticket, renew: load && !next && !readOnly);
      if (!_enabled(ticket, manual)) return;
      // Paging the history must never implicitly publish paused edits.
      if (!readOnly && !next) {
        for (final id in _shelf.pending.keys.toList()) {
          if (!_enabled(ticket, manual)) return;
          if (only != null && id != only || _conflicts.contains(id)) continue;
          try {
            await _push(ticket, manual, id);
          } on BangumiError catch (e) {
            if (!_enabled(ticket, manual)) return;
            if (e.temporary || e.status == 401) rethrow;
            _error = e;
          }
        }
      }
      if (load && _enabled(ticket, manual)) {
        await _pull(
          ticket,
          manual,
          next,
          type,
          refreshEpisodes: manual && !readOnly && type == 2,
        );
      }
      if (_current(ticket) && !readOnly && only == null) _attempt = 0;
    } catch (e) {
      if (!_current(ticket)) return;
      _error = _message(e);
      if (!readOnly &&
          _retry?.isActive != true &&
          e is BangumiError &&
          e.temporary &&
          _enabled(ticket, false) &&
          pendingCount > 0 &&
          _attempt < 4) {
        final delay = const [10, 30, 120, 300][_attempt++];
        final until = DateTime.now().add(Duration(seconds: delay));
        final retryAt = e.retryAt;
        final deadline = retryAt != null && retryAt.isAfter(until)
            ? retryAt
            : until;
        _retry = Timer(deadline.difference(DateTime.now()), () {
          if (_enabled(ticket, false)) unawaited(_sync(manual: false));
        });
      }
    }
  }

  Future<void> _pull(
    int ticket,
    bool manual,
    bool next,
    int type, {
    required bool refreshEpisodes,
  }) async {
    final prior = next ? _pages[type] : null;
    final starting = _shelf;
    // A later page may finish after a new local edit or an individual
    // detail refresh. Only the rows present at the start of this scan can
    // be removed by reaching its final page.
    final missing = prior != null
        ? Map.of(prior.missing)
        : <int, BangumiEntry>{
            for (final entry in starting.entries.values)
              if (entry.subject.type == type &&
                  !starting.pending.containsKey(entry.subjectId))
                entry.subjectId: entry,
          };
    final page = await client.collections(
      viewer!.username,
      type: type,
      offset: prior?.next ?? 0,
      limit: 100,
    );
    if (!_enabled(ticket, manual)) return;
    if (page.items.any((e) => e.subject.type != type)) {
      throw LocalizedStateError(
        'Bangumi 返回的收藏类型不符',
        'Unexpected Bangumi collection type.',
      );
    }
    bool stale(BangumiEntry item) {
      final id = item.subjectId, old = starting.entries[id];
      return type == 2 &&
          old != null &&
          (starting.staleEpisodes.contains(id) ||
              old.progress != item.progress ||
              starting.episodes.containsKey(id) &&
                  old.updatedAt != item.updatedAt);
    }

    // Refresh only changed titles already on the device. A first sync or
    // browsing the library should not trigger a request for every series.
    final details = <int, Map<int, BangumiEpisodeState>>{};
    BangumiError? detailError;
    if (refreshEpisodes) {
      for (final item in page.items) {
        final id = item.subjectId;
        if (!_enabled(ticket, manual)) return;
        if (!stale(item) ||
            pending(id) ||
            !identical(starting.entries[id], entry(id))) {
          continue;
        }
        try {
          details[id] = await client.episodeStates(id);
        } on BangumiError catch (error) {
          detailError = error;
          if (error.temporary || error.status == 401) break;
        }
      }
    }
    await _commit(ticket, (s) {
      if (!_enabled(ticket, manual)) return false;
      bool clean(int id) =>
          !s.pending.containsKey(id) &&
          identical(starting.entries[id], s.entries[id]);
      for (final item in page.items) {
        final id = item.subjectId;
        missing.remove(id);
        if (!clean(id)) continue;
        s.entries[id] = item;
        if (details[id] case final states?) {
          s.replaceEpisodes(id, states);
        } else if (stale(item)) {
          s.staleEpisodes.add(id);
        }
      }
      if (!page.hasMore) {
        for (final record in missing.entries) {
          if (clean(record.key) &&
              identical(record.value, s.entries[record.key])) {
            s.remove(record.key);
          }
        }
        missing.clear();
      }
      s.syncedAt = _now;
      return true;
    });
    if (_enabled(ticket, manual)) {
      _pages[type] = (
        next: page.hasMore ? page.nextOffset : null,
        missing: missing,
      );
    }
    if (detailError != null) throw detailError;
  }

  /// A user-requested refresh may read the title while auto-sync is paused.
  /// Never publish edits or replace any title with a pending local draft.
  Future<void> refreshSubject(int subjectId, {bool manual = false}) {
    final ticket = epoch;
    if (!_enabled(ticket, manual) || pending(subjectId)) return Future.value();
    final key = (subjectId, manual);
    return _details[key] ??= _pullDetail(ticket, subjectId, manual)
        .whenComplete(() {
          if (_current(ticket)) _details.remove(key);
        });
  }

  Future<void> _pullDetail(int ticket, int id, bool manual) async {
    final prior = entry(id);
    final priorMarks = _shelf.episodes[id];
    try {
      await _ensureOwner(ticket);
      if (!_enabled(ticket, manual) || pending(id)) return;
      final remote = await client.collection(id);
      if (!_enabled(ticket, manual)) return;
      final states = remote == null || remote.subject.type != 2
          ? const <int, BangumiEpisodeState>{}
          : await client.episodeStates(id);
      if (!_enabled(ticket, manual)) return;
      await _commit(ticket, (s) {
        if (!_enabled(ticket, manual) || pending(id)) return false;
        final current = entry(id);
        if (!identical(prior, current)) {
          // A concurrent library page can import the same row while we
          // await its episode states. Only attach to that exact revision.
          if (remote == null ||
              !sameBangumiFields(remote, current) ||
              current?.updatedAt != remote.updatedAt ||
              current?.progress != remote.progress ||
              !identical(priorMarks, s.episodes[id])) {
            return false;
          }
        }
        if (remote == null) {
          if (prior == null) return false;
          s.remove(id);
        } else {
          s.entries[id] = remote;
          if (remote.subject.type == 2) s.replaceEpisodes(id, states);
        }
        return true;
      });
    } catch (e) {
      if (_current(ticket)) {
        _error = _message(e);
        _changed();
      }
    }
  }

  /// Persist before starting the upload. While a write is in flight the
  /// next edit receives a new pending object. Acknowledgements only retire
  /// the version which actually went to the service.
  Future<void> _push(int ticket, bool manual, int id) async {
    final initial = _shelf.pending[id];
    final desired = entry(id);
    if (initial == null || desired == null) return;
    var job = initial;
    final states = _shelf.episodes[id] ?? const <int, BangumiEpisodeState>{};
    bool fresh() =>
        _enabled(ticket, manual) && identical(job, _shelf.pending[id]);
    final remote = await client.collection(id);
    if (!fresh()) return;
    final previous = remote != null && job.episodes.isNotEmpty
        ? await client.episodeStates(id)
        : <int, BangumiEpisodeState>{};
    if (!fresh()) return;
    if (job.conflicts(desired, remote, states, previous)) {
      _conflicts.add(id);
      _changed();
      return;
    }

    final edits = job.unsent(desired, remote);
    if (edits.isNotEmpty) {
      // Persist intent before dispatch. A lost response or process exit can
      // otherwise make a later undo indistinguishable from an untouched field.
      // A create already compares every field, including empty ones.
      if (job.before != null && !job.submitted.containsAll(edits.keys)) {
        final sending = job.submitting(edits.keys);
        await _commit(ticket, (s) {
          if (!fresh()) return false;
          s.pending[id] = sending;
          return true;
        });
        job = sending;
        if (!fresh()) return;
      }
      await client.saveCollection(id, edits, create: remote == null);
      if (!_enabled(ticket, manual)) return;
    }
    final acknowledged = <int, BangumiEpisodeState>{};
    for (final status in BangumiEpisodeState.values) {
      final ids = [
        for (final ep in job.episodes.keys)
          if (states[ep] == status &&
              (previous[ep] ?? BangumiEpisodeState.none) != status)
            ep,
      ];
      if (ids.isEmpty) continue;
      if (!fresh()) break;
      await client.saveEpisodes(id, ids, status);
      if (!_enabled(ticket, manual)) return;
      for (final ep in ids) {
        acknowledged[ep] = status;
      }
    }
    var saved = (remote ?? desired).copyWith(
      status: edits.containsKey('type') ? desired.status : null,
      rate: edits.containsKey('rate') ? desired.rate : null,
      comment: edits.containsKey('comment') ? desired.comment : null,
      tags: edits.containsKey('tags') ? desired.tags : null,
      isPrivate: edits.containsKey('private') ? desired.isPrivate : null,
      progress: job.episodes.isEmpty ? null : desired.progress,
      updatedAt: desired.updatedAt,
    );
    if (fresh() && job.episodes.isNotEmpty) {
      // The service derives ep_status from the full collection, including
      // changes made elsewhere. Never increment an already watched episode
      // just because playback started before detail data arrived.
      if (acknowledged.isEmpty && remote != null) {
        saved = saved.copyWith(progress: remote.progress);
      } else if (remote != null) {
        try {
          final actual = await client.collection(id);
          if (actual != null) saved = saved.copyWith(progress: actual.progress);
        } on BangumiError {
          // A successful PATCH remains acknowledged. Refresh on the next pull.
        }
      }
    }
    await _commit(ticket, (s) {
      final current = s.pending[id];
      if (current == null) return false;
      if (identical(job, current)) {
        s.pending.remove(id);
        s.entries[id] = saved;
        if (job.episodes.isNotEmpty) {
          s.replaceEpisodes(id, {...previous, ...acknowledged});
        }
        s.syncedAt = _now;
      } else {
        // Keep the newer draft. Its baseline now includes the exact fields
        // the earlier request accepted, so reverting an edit still works.
        s.entries[id] = BangumiPending(
          desired,
          current.episodes,
        ).merge(s.entries[id]!, saved);
        s.pending[id] = BangumiPending(saved, {
          ...current.episodes,
          ...acknowledged,
        });
      }
      return true;
    });
  }

  Future<void> save(
    BangumiEntry item, {
    BangumiEntry? expected,
    bool verify = false,
  }) async {
    final ticket = epoch;
    await _commit(ticket, (s) {
      final old = s.entries[item.subjectId];
      if ((verify || expected != null) && !sameBangumiFields(expected, old)) {
        throw LocalizedStateError(
          '收藏已更新，请重新打开后再修改',
          'The collection changed. Reopen the editor.',
        );
      }
      validateBangumiEntry(item, previous: old);
      s.put(
        item.copyWith(
          comment: item.comment.trim(),
          tags: List.unmodifiable(item.tags),
          progress: old?.progress ?? item.progress,
          updatedAt: _now,
        ),
        enqueue: viewer != null,
      );
      return true;
    });
    if (_current(ticket)) unawaited(_sync(manual: false));
  }

  Future<void> removeLocal(int id) async {
    if (viewer != null) {
      throw LocalizedStateError(
        '请在 Bangumi 网站移除收藏',
        'Remove this collection on the Bangumi website.',
      );
    }
    await _commit(epoch, (s) {
      s.remove(id);
      return true;
    });
  }

  Future<void> setEpisode(
    BangumiSubject subject,
    BangumiEpisode episode,
    BangumiEpisodeState state,
  ) => setEpisodes(subject, [episode], state);

  Future<void> setEpisodes(
    BangumiSubject subject,
    List<BangumiEpisode> episodes,
    BangumiEpisodeState state,
  ) async {
    if (episodes.isEmpty) return;
    if (subject.type != 2 ||
        subject.id <= 0 ||
        episodes.any(
          (e) => e.id <= 0 || e.subjectId != 0 && e.subjectId != subject.id,
        )) {
      throw LocalizedArgumentError(
        '章节与条目不匹配',
        'Episode does not belong to this title.',
      );
    }
    final ticket = epoch;
    await _commit(ticket, (s) {
      final old = s.entries[subject.id];
      s.mark(subject, episodes, state, enqueue: viewer != null, now: _now);
      return !identical(old, s.entries[subject.id]);
    });
    if (_current(ticket)) unawaited(_sync(manual: false));
  }

  /// Automatic playback can advance an existing account entry, but must
  /// never publish a new title on behalf of the user.
  Future<void> markWatched(
    BangumiSubject subject,
    BangumiEpisode episode,
  ) async {
    if (subject.type != 2) return;
    if (viewer != null && entry(subject.id) == null) {
      // The title may be older than the first library page. Confirm that it
      // is already tracked before an automatic playback update.
      final ticket = epoch;
      await refreshSubject(subject.id);
      if (!_current(ticket) || entry(subject.id) == null) return;
    }
    if (episodeState(episode.id) == BangumiEpisodeState.watched) return;
    await setEpisode(subject, episode, BangumiEpisodeState.watched);
  }

  Future<BangumiComparison> compare(int id) async {
    final ticket = epoch;
    final job = _shelf.pending[id];
    if (!_enabled(ticket, true) || job == null) throw _entryChanged();
    bool fresh() =>
        _enabled(ticket, true) && identical(_shelf.pending[id], job);
    await _ensureOwner(ticket);
    if (!fresh()) throw _entryChanged();
    final remote = await client.collection(id);
    if (!fresh()) throw _entryChanged();
    final states = remote != null && job.episodes.isNotEmpty
        ? await client.episodeStates(id)
        : const <int, BangumiEpisodeState>{};
    if (!fresh()) throw _entryChanged();
    return (
      remote: remote,
      localStates: {for (final ep in job.episodes.keys) ep: episodeState(ep)},
      remoteStates: {
        for (final ep in job.episodes.keys)
          ep: states[ep] ?? BangumiEpisodeState.none,
      },
    );
  }

  Future<void> resolve(
    int id, {
    required bool keepLocal,
    Map<int, BangumiEpisodeState>? expectedEpisodes,
    BangumiEntry? expected,
    bool verify = false,
  }) async {
    final ticket = epoch;
    if (!_enabled(ticket, true) || !pending(id)) return;
    final job = _shelf.pending[id]!;
    await _ensureOwner(ticket);
    if (!_enabled(ticket, true) || !identical(job, _shelf.pending[id])) return;
    final remote = await client.collection(id);
    if (!_current(ticket)) return;
    if (verify &&
        (!sameBangumiFields(expected, remote) ||
            expected?.progress != remote?.progress ||
            expected?.updatedAt != remote?.updatedAt)) {
      throw LocalizedStateError(
        '云端收藏有新修改，请重新核对',
        'This collection changed on Bangumi. Review it again.',
      );
    }
    final states = remote == null || remote.subject.type != 2
        ? <int, BangumiEpisodeState>{}
        : await client.episodeStates(id);
    if (!_enabled(ticket, true)) return;
    if (expectedEpisodes != null &&
        (expectedEpisodes.length != job.episodes.length ||
            job.episodes.keys.any(
              (ep) =>
                  (states[ep] ?? BangumiEpisodeState.none) !=
                  expectedEpisodes[ep],
            ))) {
      throw _entryChanged();
    }
    bool replaced = false;
    await _commit(ticket, (s) {
      if (!identical(job, s.pending[id])) return false;
      replaced = true;
      if (keepLocal) {
        s.entries[id] = job.merge(s.entries[id]!, remote);
        s.pending[id] = BangumiPending(remote, {
          for (final ep in job.episodes.keys) ep: states[ep],
        });
      } else {
        s.remove(id);
        if (remote != null) {
          s.entries[id] = remote;
          if (remote.subject.type == 2) s.replaceEpisodes(id, states);
        }
      }
      return true;
    });
    if (!_current(ticket) || !replaced) return;
    _conflicts.remove(id);
    _changed();
    if (keepLocal) await _sync(manual: true, only: id);
  }

  Future<void> addFavorite(BangumiPerson person) async {
    final ticket = epoch;
    final key = (person.isCharacter, person.id);
    if (!_enabled(ticket, true)) {
      throw LocalizedStateError('请先连接 Bangumi 账号', 'Connect to Bangumi first.');
    }
    if (!_favorites.add(key)) return;
    try {
      await _ensureOwner(ticket);
      if (!_enabled(ticket, true)) {
        throw LocalizedStateError(
          '账号已变更，请重试',
          'The account changed. Try again.',
        );
      }
      await client.addFavorite(person);
    } finally {
      if (_current(ticket)) {
        _favorites.remove(key);
        _changed();
      }
    }
  }

  Future<List<BangumiEntry>> localEntries() async =>
      BangumiShelf.restore(await _store.read(null)).entries.values.toList();

  /// Explicit import only. Skip any existing remote title, including a
  /// private one outside the pages loaded in the library, and keep guest data.
  Future<int> importLocal(Set<int> selected) async {
    final ticket = epoch;
    if (!_enabled(ticket, true) || selected.isEmpty || _importing) return 0;
    _importing = true;
    _changed();
    int count = 0;
    try {
      await _ensureOwner(ticket);
      if (!_enabled(ticket, true)) return 0;
      final guest = BangumiShelf.restore(await _store.read(null));
      for (final id in selected) {
        if (!_enabled(ticket, true)) break;
        final local = guest.entries[id];
        if (local == null || entry(id) != null) continue;
        if (await client.collection(id) != null) continue;
        if (!_enabled(ticket, true)) break;
        await _commit(ticket, (s) {
          if (s.entries.containsKey(id)) return false;
          final states =
              guest.episodes[id] ?? const <int, BangumiEpisodeState>{};
          s.entries[id] = local.copyWith(isPrivate: true, updatedAt: _now);
          s.episodes[id] = states;
          s.pending[id] = BangumiPending(null, {
            for (final ep in states.keys) ep: null,
          });
          count++;
          return true;
        });
      }
    } finally {
      if (_current(ticket)) {
        _importing = false;
        _changed();
        if (count > 0) unawaited(_sync(manual: false));
      }
    }
    return count;
  }

  /// No automatic retry. Protect against double taps and process death in
  /// the gap between a successful request and its response. Only the owner
  /// can release an uncertain operation after checking the website.
  Future<BangumiIndex> writeIndex(
    BangumiIndexEdit edit, {
    required int expectedEpoch,
    bool Function()? active,
    VoidCallback? onSending,
  }) async {
    void check() {
      if (!_enabled(expectedEpoch, true) || active?.call() == false) {
        throw LocalizedStateError(
          '连接已变更，请重新确认',
          'Connection changed. Review your choice again.',
        );
      }
    }

    check();
    final id = viewer!.id;
    if (!_indexWriters.add(id)) {
      throw LocalizedStateError(
        '正在提交目录修改，请稍候',
        'An index change is already in progress.',
      );
    }
    try {
      final marker = (id, edit.key);
      if (_uncertainIndexes.contains(marker) ||
          await _store.unconfirmed(id, edit.key)) {
        throw BangumiIndexUnconfirmed();
      }
      check();
      await _ensureOwner(expectedEpoch, renew: true);
      check();
      final submit = await client.prepareIndexEdit(edit, viewer!, check);
      check();
      onSending?.call();
      await _store.markIndex(id, edit.key, true);
      if (!_enabled(expectedEpoch, true) || active?.call() == false) {
        await _store.markIndex(id, edit.key, false);
        throw _entryChanged();
      }
      final BangumiIndex result;
      try {
        result = await submit();
      } catch (e) {
        // A transport failure or malformed success body gives no proof the
        // server rolled back. Only explicit rejections can safely release it.
        if (_current(expectedEpoch) &&
            e is BangumiError &&
            const {400, 401, 403, 404, 405, 409, 429}.contains(e.status)) {
          await _store.markIndex(id, edit.key, false);
          rethrow;
        }
        _uncertainIndexes.add(marker);
        throw BangumiIndexUnconfirmed();
      }
      try {
        await _store.markIndex(id, edit.key, false);
      } catch (_) {
        // A preference backend may evict its memory cache before persistence
        // fails. Do not let the user resubmit an already accepted change.
        _uncertainIndexes.add(marker);
        throw BangumiIndexUnconfirmed();
      }
      if (_current(expectedEpoch)) _indexVersion++;
      if (_current(expectedEpoch) &&
          (edit.action == BangumiIndexAction.save ||
              edit.action == BangumiIndexAction.remove)) {
        _savedIndexes[result.id] = edit.action == BangumiIndexAction.save;
        _changed();
      }
      return result;
    } finally {
      _indexWriters.remove(id);
    }
  }

  Future<void> confirmIndexChecked(
    BangumiIndexEdit edit, {
    required int expectedEpoch,
  }) async {
    if (!_enabled(expectedEpoch, true) || _indexWriters.contains(viewer?.id)) {
      throw _entryChanged();
    }
    final id = viewer!.id;
    await _store.markIndex(id, edit.key, false);
    _uncertainIndexes.remove((id, edit.key));
    if (_current(expectedEpoch)) _indexVersion++;
  }

  /// Explicitly updates Bangumi book chapter (`ep_status`) and/or volume
  /// (`vol_status`) progress while preserving untouched counts and privacy.
  Future<BangumiEntry?> saveBookProgress({
    required int subjectId,
    int? episodes,
    int? volumes,
    required int expectedEpoch,
  }) async {
    if (subjectId <= 0 ||
        (episodes != null && episodes < 0) ||
        (volumes != null && volumes < 0)) {
      throw LocalizedArgumentError('无效的阅读进度', 'Invalid reading progress.');
    }
    if (!_enabled(expectedEpoch, true)) {
      throw _entryChanged();
    }
    final remote = await client.collection(subjectId);
    if (!_enabled(expectedEpoch, true)) return null;
    if (remote != null && remote.subject.type != 1) {
      throw LocalizedStateError(
        '该条目不是书籍类型，无法回写卷话进度。',
        'This Bangumi subject is not a book entry.',
      );
    }
    final nextEp = episodes != null && episodes != remote?.progress
        ? episodes
        : null;
    final nextVol = volumes != null && volumes != remote?.volumes
        ? volumes
        : null;
    if (nextEp == null && nextVol == null) {
      return remote;
    }
    await client.saveBookProgress(
      subjectId,
      episodes: nextEp,
      volumes: nextVol,
      // Creating a brand-new book record starts in "reading" (type 3).
      status: remote == null ? BangumiStatus.watching : null,
      // Preserve existing privacy; never flip private entries public implicitly.
      isPrivate: remote?.isPrivate == true ? true : null,
      create: remote == null,
    );
    if (!_enabled(expectedEpoch, true)) return null;
    final updated = await client.collection(subjectId);
    if (!_enabled(expectedEpoch, true)) return null;
    if (updated != null) {
      await _commit(expectedEpoch, (s) {
        if (!_current(expectedEpoch)) return false;
        s.entries[subjectId] = updated;
        s.syncedAt = _now;
        return true;
      });
    }
    return updated;
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _login++;
    _retry?.cancel();
    client.dispose();
    super.dispose();
  }
}
