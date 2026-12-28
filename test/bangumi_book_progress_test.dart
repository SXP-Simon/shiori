import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi/bangumi_shelf.dart';

BangumiEntry _record({int? volumes, int type = 1}) => BangumiEntry.fromJson({
  'subject_id': 7,
  'subject_type': type,
  'subject': {
    'id': 7,
    'name': 'Summer garden',
    'platform': '漫画',
    'eps': 276,
    'volumes': 24,
    'total_episodes': 1000,
    'locked': true,
    'nsfw': true,
  },
  'type': BangumiStatus.watching.code,
  'ep_status': 14,
  'vol_status': ?volumes,
});

BangumiShelf _reopen(BangumiShelf shelf) =>
    BangumiShelf.restore(jsonDecode(jsonEncode(shelf.toJson())) as BangumiJson);

void main() {
  test('Book units and totals survive both full and compact storage', () {
    final original = _record(volumes: 2);
    final copy = BangumiEntry.fromJson(original.toJson());
    final shelf = BangumiShelf()..put(copy, enqueue: false);
    shelf.put(copy.copyWith(rate: 8), enqueue: true);
    final restored = _reopen(shelf);
    for (final record in [
      original,
      copy,
      restored.entries[7]!,
      restored.pending[7]!.before!,
    ]) {
      expect(record.subject.type, 1);
      expect(record.subject.locked, isTrue);
      expect(record.subject.nsfw, isTrue);
      expect((record.progress, record.subject.eps), (14, 276));
      expect((record.volumeProgress, record.subject.volumes), (2, 24));
    }
    expect(restored.pending[7]!.edits(restored.entries[7]!), {'rate': 8});
  });

  test('A missing legacy volume count stays distinct from a real zero', () {
    final old = _record();
    final modern = _record(volumes: 0);
    expect(old.volumeProgress, isNull);
    expect(old.toJson().containsKey('vol_status'), isFalse);
    expect(modern.volumeProgress, 0);
    expect(modern.toJson()['vol_status'], 0);
    final restored = _reopen(BangumiShelf()..put(old, enqueue: false));
    expect(restored.entries[7]!.volumeProgress, isNull);
  });

  test(
    'Ignore volume counters outside books and reject conflicting subject types',
    () {
      for (final type in [2, 3, 4, 6]) {
        final item = _record(type: type, volumes: 3);
        expect(item.progress, 14);
        expect(item.volumeProgress, isNull);
        expect(item.toJson().containsKey('vol_status'), isFalse);
      }
      expect(
        () => BangumiEntry.fromJson({..._record().toJson(), 'subject_type': 2}),
        throwsFormatException,
      );
    },
  );
}
