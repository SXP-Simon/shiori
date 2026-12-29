import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/data/reading/local_reading_store.dart';

const _key = 'shiori_reading_positions_v1';
const _epub = LocalBookFormat.epub;
const _cbz = LocalBookFormat.cbz;
const _position = LocalReadingPosition(section: 7, offset: 12);
final _file = Uint8List.fromList(utf8.encode('private Japanese light novel'));

class _Preferences extends Fake implements SharedPreferences {
  Object? value;
  bool acknowledge = true;
  bool broken = false;
  Completer<bool>? writing;
  final writes = <String?>[];

  @override
  Object? get(String key) {
    expect(key, _key);
    if (broken) throw StateError('storage unavailable');
    return value;
  }

  Future<bool> _set(String key, String? data) async {
    expect(key, _key);
    // Simulate the plugin's optimistic cache even on failed writes.
    value = data;
    if (broken) throw StateError('disk full');
    writes.add(data);
    return writing == null ? acknowledge : await writing!.future;
  }

  @override
  Future<bool> setString(String key, String value) => _set(key, value);

  @override
  Future<bool> remove(String key) => _set(key, null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'resumes the same bytes only, without storing names or contents',
    () async {
      SharedPreferences.setMockInitialValues({'keep': true});
      final first = await LocalReadingStore().open(_epub, _file);
      expect(first.initial, isNull);
      expect(await first.save(_position), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), unorderedEquals([_key, 'keep']));
      expect(jsonDecode(prefs.getString(_key)!), {
        'epub:${sha256.convert(_file)}': [7, 12],
      });
      final next = LocalReadingStore();
      final resumed = await next.open(_epub, Uint8List.fromList(_file));
      expect(resumed.initial?.section, 7);
      expect(resumed.initial?.offset, 12);
      final other = await next.open(_cbz, _file);
      expect(other.initial, isNull);
      expect(await other.save(const LocalReadingPosition(section: 0)), isTrue);
      expect((await next.open(_epub, Uint8List(2))).initial, isNull);
      expect(await resumed.forget(), isTrue);
      expect((await next.open(_epub, _file)).initial, isNull);
      expect((await next.open(_cbz, _file)).initial?.section, 0);
      expect(await next.clear(), isTrue);
      expect(prefs.getKeys(), {'keep'});
    },
  );

  late _Preferences prefs;
  late LocalReadingStore store;
  setUp(() {
    prefs = _Preferences();
    store = LocalReadingStore(preferences: () async => prefs);
  });

  test(
    'keeps only 64 recently written books, refreshing an older one',
    () async {
      Future<LocalReadingSession> open(int i) =>
          store.open(_cbz, Uint8List.fromList([i]));
      for (var i = 0; i < 64; i++) {
        expect(await (await open(i)).save(_position), isTrue);
      }
      expect(await (await open(0)).save(_position), isTrue);
      expect(await (await open(64)).save(_position), isTrue);
      expect(jsonDecode(prefs.value! as String), hasLength(64));
      expect((await open(0)).initial?.section, 7);
      expect((await open(1)).initial, isNull);
      expect((await open(64)).initial?.section, 7);
    },
  );

  test(
    'malformed positions cannot block reading or carry through a save',
    () async {
      final id = 'epub:${sha256.convert(_file)}';
      for (final raw in [
        42,
        '{',
        '[]',
        'x' * 20000,
        jsonEncode({
          id: [-1, 4],
        }),
        jsonEncode({
          id: [1, 0x80000000],
        }),
        jsonEncode({
          id: ['3', 5],
        }),
        jsonEncode({
          id: [1, 2, 3],
          '/private/path': [0, 0],
        }),
      ]) {
        prefs.value = raw;
        final reader = await LocalReadingStore(
          preferences: () async => prefs,
        ).open(_epub, _file);
        expect(reader.initial, isNull);
        expect(
          await reader.save(const LocalReadingPosition(section: -1)),
          isFalse,
        );
        expect(
          await reader.save(const LocalReadingPosition(section: 2, offset: -1)),
          isFalse,
        );
        expect(await reader.save(_position), isTrue);
        expect(jsonDecode(prefs.value! as String), {
          id: [7, 12],
        });
      }
    },
  );

  test(
    'reopening a file prevents late saves or clears from an older route',
    () async {
      final old = await store.open(_epub, _file);
      final current = await store.open(_epub, _file);
      expect(await current.save(_position), isTrue);
      expect(await old.save(const LocalReadingPosition(section: 1)), isFalse);
      expect(await old.forget(), isFalse);
      expect((await store.open(_epub, _file)).initial?.section, 7);
      expect(prefs.writes, hasLength(1));
    },
  );

  test('a queued open cannot take over after its reader closes', () async {
    final current = await store.open(_cbz, _file);
    final gate = prefs.writing = Completer<bool>();
    final write = current.save(_position);
    var active = true;
    final pending = store.openIdentified(
      _cbz,
      LocalBookFingerprint(_file),
      active: () => active,
    );
    await Future<void>.delayed(Duration.zero);
    active = false;
    gate.complete(true);
    expect(await write, isTrue);
    expect(await pending, isNull);
    expect(await current.forget(), isTrue);
  });

  test('closing during the initial preference read cancels the open', () async {
    final gate = Completer<SharedPreferences>();
    final delayed = LocalReadingStore(preferences: () => gate.future);
    var active = true;
    final pending = delayed.openIdentified(
      _cbz,
      LocalBookFingerprint(_file),
      active: () => active,
    );
    await Future<void>.delayed(Duration.zero);
    active = false;
    gate.complete(prefs);
    expect(await pending, isNull);
    expect(prefs.writes, isEmpty);
  });

  test(
    'clearing follows a slow write and invalidates pending sessions',
    () async {
      final session = await store.open(_epub, _file);
      final gate = prefs.writing = Completer<bool>();
      final first = session.save(_position);
      final clear = store.clear();
      final stale = session.save(const LocalReadingPosition(section: 3));
      await Future<void>.delayed(Duration.zero);
      expect(prefs.writes, hasLength(1));
      gate.complete(true);
      expect(await first, isTrue);
      expect(await clear, isTrue);
      expect(await stale, isFalse);
      expect(prefs.writes, [isA<String>(), isNull]);
      expect((await store.open(_epub, _file)).initial, isNull);
    },
  );

  test(
    'failed writes do not turn into a resume or erase confirmed data',
    () async {
      final reader = await store.open(_epub, _file);
      prefs.acknowledge = false;
      expect(await reader.save(_position), isFalse);
      final reopened = await store.open(_epub, _file);
      expect(reopened.initial, isNull);
      prefs.acknowledge = true;
      expect(await reopened.save(_position), isTrue);
      prefs.broken = true;
      expect(await store.clear(), isFalse);
      expect(await reopened.forget(), isFalse);
      prefs.broken = false;
      expect((await store.open(_epub, _file)).initial?.section, 7);
      expect(await store.clear(), isTrue);
    },
  );

  test('temporary read failure does not overwrite existing history', () async {
    prefs.value = jsonEncode({
      'cbz:${sha256.convert(_file)}': [9, 0],
    });
    prefs.broken = true;
    final session = await store.open(_epub, _file);
    expect(session.initial, isNull);
    expect(await session.save(_position), isFalse);
    expect(prefs.writes, isEmpty);
    prefs.broken = false;
    expect(await session.save(_position), isTrue);
    expect((await store.open(_cbz, _file)).initial?.section, 9);
  });
}
