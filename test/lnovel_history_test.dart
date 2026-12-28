import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/lnovel_history.dart';

class _Preferences extends Fake implements SharedPreferences {
  Object? value;
  bool ok = true;
  Completer<bool>? pause;
  final started = Completer<void>();

  @override
  Object? get(String key) => value;

  @override
  Future<bool> setString(String key, String next) async {
    if (!started.isCompleted) started.complete();
    value = next;
    return await pause?.future ?? ok;
  }

  @override
  Future<bool> remove(String key) async {
    value = null;
    return ok;
  }
}

void main() {
  late _Preferences prefs;
  late LNovelHistory history;
  LNovelHistory fresh() => LNovelHistory(preferences: () async => prefs);
  Future<LNovelRecordResult> opened(int book, int volume) =>
      history.remember(book, volume, Future.value(true));

  setUp(() {
    prefs = _Preferences();
    history = fresh();
  });

  test(
    'a pending or declined handoff never replaces a previous choice',
    () async {
      expect(await opened(7, 90), LNovelRecordResult.saved);
      final launch = Completer<bool>();
      final saving = history.remember(7, 91, launch.future);
      expect(await history.lastFor(7, [90, 91]), 90);
      expect(prefs.value, '[[7,90]]');
      launch.complete(false);
      expect(await saving, LNovelRecordResult.ignored);
      expect(await fresh().lastFor(7, [91, 90]), 90);
      expect(await fresh().lastFor(9, [90]), isNull);
    },
  );

  test('the latest choice wins and other books remain independent', () async {
    final first = Completer<bool>();
    final earlier = history.remember(7, 90, first.future);
    await Future.wait([opened(7, 91), opened(8, 50)]);
    first.complete(true);
    expect(await earlier, LNovelRecordResult.ignored);
    expect(await fresh().lastFor(7, [90, 91]), 91);
    expect(await history.clear(book: 7), isTrue);
    expect(await fresh().lastFor(7, [90, 91]), isNull);
    expect(await fresh().lastFor(8, [50]), 50);
  });

  test('removal or clearing invalidates late browser replies', () async {
    for (final action in ['unlisted', 'one', 'all']) {
      await opened(7, 90);
      final launch = Completer<bool>();
      final saving = history.remember(7, 91, launch.future);
      if (action == 'unlisted') {
        expect(await history.lastFor(7, [92]), isNull);
      } else {
        expect(await history.clear(book: action == 'one' ? 7 : null), isTrue);
      }
      launch.complete(true);
      expect(await saving, LNovelRecordResult.ignored);
      expect(await fresh().lastFor(7, [90, 91]), isNull);
      expect(prefs.value, isNull);
    }
  });

  test('finished storage work releases the previous async zone', () async {
    var finished = false;
    var scheduledAfterExit = 0;
    await runZoned(
      () async => expect(await opened(7, 90), LNovelRecordResult.saved),
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, task) {
          if (finished) scheduledAfterExit++;
          parent.scheduleMicrotask(zone, task);
        },
      ),
    );
    finished = true;
    expect(await history.lastFor(7, [90]), 90);
    expect(scheduledAfterExit, 0);
  });

  test('clear all follows any storage write already in flight', () async {
    prefs.pause = Completer<bool>();
    final saving = opened(7, 91);
    await prefs.started.future;
    final clearing = history.clear();
    prefs.pause!.complete(true);
    await saving;
    expect(await clearing, isTrue);
    expect(prefs.value, isNull);
  });

  test(
    'retains 32 integer pairs and reopens by ID even after reordering',
    () async {
      for (var id = 1; id <= 32; id++) {
        await opened(id, 1000 + id);
      }
      await opened(1, 145411);
      await opened(33, 1033);
      final data = jsonDecode(prefs.value as String) as List;
      expect(data, [
        for (var id = 3; id <= 32; id++) [id, 1000 + id],
        [1, 145411],
        [33, 1033],
      ]);
      expect(await fresh().lastFor(2, [1002]), isNull);
      expect(await fresh().lastFor(1, [542, 145411, 99]), 145411);
      expect(await fresh().lastFor(1, [99, 542]), isNull);
      expect(await fresh().lastFor(1, [145411]), isNull);
    },
  );

  test(
    'failed writes, corrupt preferences and invalid IDs never create a marker',
    () async {
      prefs.value = '[[1,-2],["4",5],[1,3,"extra"],[1,2147483648]]';
      expect(await history.lastFor(1, [-2, 3, 2147483648]), isNull);
      expect(await opened(-7, 80), LNovelRecordResult.ignored);
      prefs.value = '{broken';
      expect(await fresh().lastFor(1, [1]), isNull);
      prefs.ok = false;
      expect(await opened(7, 123), LNovelRecordResult.failed);
      expect(await history.lastFor(7, [123]), isNull);
      prefs.ok = true;
      await opened(7, 124);
      prefs.ok = false;
      expect(await history.clear(), isFalse);
      expect(await history.lastFor(7, [124]), 124);
      history = LNovelHistory(
        preferences: () async => throw StateError('offline'),
      );
      expect(await opened(7, 123), LNovelRecordResult.failed);
      expect(await history.lastFor(7, [123]), isNull);
    },
  );
}
