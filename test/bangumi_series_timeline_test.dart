import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/ui/bangumi/series_timeline.dart';

void main() {
  const s1 = BangumiSubject(
    id: 4214,
    nameCn: '圣母在上',
    date: '2004-01-07',
    platform: 'TV',
    eps: 13,
  );
  const s2 = BangumiSubject(
    id: 4215,
    nameCn: '圣母在上 春',
    date: '2004-07-04',
    platform: 'TV',
    eps: 13,
  );
  const s3 = BangumiSubject(
    id: 4216,
    nameCn: '圣母在上 第3季',
    date: '2006-11-29',
    platform: 'OVA',
    eps: 5,
  );
  const s4 = BangumiSubject(
    id: 4217,
    nameCn: '圣母在上 第4季',
    date: '2009-01-03',
    platform: 'TV',
    eps: 13,
  );

  // Sparse relation stubs mimicking Bangumi /v0/subjects/{id}/subjects
  BangumiSubject stub(BangumiSubject s, String relation) => BangumiSubject(
    id: s.id,
    nameCn: s.nameCn,
    type: s.type,
    relation: relation,
  );

  final graph = <int, List<BangumiSubject>>{
    4214: [
      stub(s2, '续集'),
      const BangumiSubject(id: 9999, type: 1, nameCn: '原作小说', relation: '书籍'),
    ],
    4215: [stub(s1, '前传'), stub(s3, '续集')],
    4216: [stub(s2, '前传'), stub(s4, '续集')],
    4217: [stub(s3, '前传')],
  };
  final subjects = {4214: s1, 4215: s2, 4216: s3, 4217: s4};

  for (final origin in [s1, s2, s3, s4]) {
    test(
      'resolves full 4-season chain identically starting from ${origin.nameCn}',
      () async {
        final chain = await resolveBangumiSeriesChain(
          origin: origin,
          initialRelations: graph[origin.id]!,
          fetchRelations: (id) async => graph[id] ?? const [],
          fetchSubject: (id) async => subjects[id],
        );

        expect(chain.map((s) => s.id).toList(), [4214, 4215, 4216, 4217]);
        expect(chain.first.nameCn, '圣母在上');
        expect(chain[0].year, 2004);
        expect(chain[0].platform, 'TV');
        expect(chain[2].platform, 'OVA');
        expect(chain[2].episodeCount, 5);
        expect(chain[3].year, 2009);
      },
    );
  }

  test('handles cycles and duplicate edges safely', () async {
    const a = BangumiSubject(id: 1, nameCn: 'A', date: '2020-01-01');
    const b = BangumiSubject(id: 2, nameCn: 'B', date: '2021-01-01');
    final cyclic = <int, List<BangumiSubject>>{
      1: [stub(b, '续集'), stub(b, '前传')],
      2: [stub(a, '前传'), stub(a, '续集')],
    };
    final chain = await resolveBangumiSeriesChain(
      origin: a,
      initialRelations: cyclic[1]!,
      fetchRelations: (id) async => cyclic[id] ?? const [],
      fetchSubject: (id) async => id == 1 ? a : b,
    );
    expect(chain.map((s) => s.id).toList(), [1, 2]);
  });
}
