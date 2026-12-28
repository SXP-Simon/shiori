/// Canonical Bangumi anime tag taxonomy aligned with Animeko's
/// `CanonicalTagKind` and Bangumi Wiki (`https://bgm.tv/wiki/tag/list`).
///
/// Excludes R18 because Shiori queries Bangumi with `nsfw: false`.
library;

/// Maximum number of tags sent in a single Bangumi search request.
const bgmMaxSearchTags = 6;

/// Canonical tag categories ordered by everyday anime discovery frequency
/// for compact mobile filter bars.
enum BgmTagKind {
  genre(
    zh: '类型',
    en: 'Genre',
    tags: [
      '科幻',
      '喜剧',
      '百合',
      '校园',
      '惊悚',
      '后宫',
      '机战',
      '悬疑',
      '恋爱',
      '奇幻',
      '推理',
      '运动',
      '耽美',
      '音乐',
      '战斗',
      '冒险',
      '萌系',
      '穿越',
      '玄幻',
      '乙女',
      '恐怖',
      '历史',
      '日常',
      '剧情',
      '武侠',
      '美食',
      '职场',
    ],
  ),
  source(zh: '来源', en: 'Source', tags: ['原创', '漫画改', '小说改', '游戏改']),
  category(
    zh: '分类',
    en: 'Format',
    tags: ['TV', '剧场版', 'OVA', 'WEB', '短片', '动态漫画', 'MV', 'CM', 'PV'],
  ),
  setting(
    zh: '设定',
    en: 'Setting',
    tags: [
      '异世界',
      '魔法少女',
      '超能力',
      '偶像',
      '乐队',
      '赛博朋克',
      '末世',
      '网游',
      '宫廷',
      '都市',
      '性转',
      '龙傲天',
      '凤傲天',
    ],
  ),
  emotion(
    zh: '情绪',
    en: 'Mood',
    tags: ['热血', '治愈', '温情', '催泪', '纯爱', '友情', '致郁'],
  ),
  region(
    zh: '地区',
    en: 'Region',
    tags: [
      '日本',
      '中国',
      '欧美',
      '美国',
      '法国',
      '韩国',
      '英国',
      '俄罗斯',
      '苏联',
      '香港',
      '台湾',
      '捷克',
    ],
  ),
  audience(
    zh: '受众',
    en: 'Audience',
    tags: ['少年向', '少女向', '青年向', '女性向', '子供向', 'BL', 'GL'],
  ),
  character(
    zh: '角色',
    en: 'Character',
    tags: [
      '群像',
      '美少女',
      '美少年',
      '兽耳',
      '傲娇',
      '萝莉',
      '制服',
      '女仆',
      '吸血鬼',
      '妹控',
      '兄控',
      '伪娘',
      '电波',
      '动物',
      '僵尸',
      '巨乳',
      '正太',
    ],
  ),
  technology(
    zh: '技术',
    en: 'Tech',
    tags: ['3D', '三渲二', '黑白', '水墨', '定格', '粘土', '剪纸', '转描'],
  ),
  series(
    zh: '系列',
    en: 'Series',
    tags: [
      '高达',
      'Fate',
      '柯南',
      '物语系列',
      '进击的巨人',
      '刀剑神域',
      '光之美少女',
      '哆啦A梦',
      '空之境界',
      '东方',
    ],
  );

  const BgmTagKind({required this.zh, required this.en, required this.tags});

  final String zh;
  final String en;
  final List<String> tags;

  static final Map<String, BgmTagKind> _index = {
    for (final kind in BgmTagKind.values)
      for (final tag in kind.tags) tag: kind,
  };

  /// Returns the canonical category for [tag], or `null` if it is a custom tag.
  static BgmTagKind? matchOrNull(String tag) => _index[tag];
}

/// Parses comma-separated tags (ASCII or CJK comma), deduplicates while
/// preserving order, and caps at [bgmMaxSearchTags].
List<String> bgmParseTags(String raw) {
  final seen = <String>{};
  final result = <String>[];
  for (final part in raw.split(RegExp(r'[,，]'))) {
    final trimmed = part.trim();
    if (trimmed.isEmpty || !seen.add(trimmed)) continue;
    result.add(trimmed);
    if (result.length >= bgmMaxSearchTags) break;
  }
  return result;
}

/// Formats a list of tags into the canonical comma-separated representation.
String bgmFormatTags(Iterable<String> tags) =>
    bgmParseTags(tags.join(', ')).join(', ');

/// Returns the subset of [selected] tags belonging to [kind].
List<String> bgmTagsForKind(List<String> selected, BgmTagKind kind) => [
  for (final tag in selected)
    if (BgmTagKind.matchOrNull(tag) == kind) tag,
];

/// Returns tags in [selected] that do not belong to any canonical [BgmTagKind].
List<String> bgmCustomTags(List<String> selected) => [
  for (final tag in selected)
    if (BgmTagKind.matchOrNull(tag) == null) tag,
];

/// Returns the current anime quarter (1=Winter, 2=Spring, 3=Summer, 4=Fall)
/// for calendar [month] (1..12).
int bgmQuarterForMonth(int month) => switch (month) {
  <= 3 => 1,
  <= 6 => 2,
  <= 9 => 3,
  _ => 4,
};

/// Computes Bangumi search `airDates` bounds (`>=YYYY-MM-DD`, `<YYYY-MM-DD`).
///
/// - When [year] is `null`, returns an empty list.
/// - When [season] (`1..4`) is provided, covers the full 3-month quarter
///   (Q1: Jan–Mar, Q2: Apr–Jun, Q3: Jul–Sep, Q4: Oct–Dec).
/// - Otherwise when [month] (`1..12`) is provided, covers that single month.
/// - Otherwise covers the entire natural year.
List<String> bgmBuildAirDates({int? year, int? season, int? month}) {
  if (year == null) return const [];
  String iso(int y, int m) =>
      DateTime.utc(y, m).toIso8601String().substring(0, 10);
  if (season != null && season >= 1 && season <= 4) {
    final startMonth = (season - 1) * 3 + 1;
    return ['>=${iso(year, startMonth)}', '<${iso(year, startMonth + 3)}'];
  }
  if (month != null && month >= 1 && month <= 12) {
    return ['>=${iso(year, month)}', '<${iso(year, month + 1)}'];
  }
  return ['>=${iso(year, 1)}', '<${iso(year + 1, 1)}'];
}
