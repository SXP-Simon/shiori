part of 'anilist_models.dart';

typedef AniListJson = Map<String, dynamic>;

AniListJson _object(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

Iterable<AniListJson> _objects(Object? value) sync* {
  if (value is! List) return;
  for (final item in value) {
    if (item is Map) yield _object(item);
  }
}

String _string(Object? value) => value?.toString().trim() ?? '';

List<String> _strings(Object? value) => value is List
    ? value.map(_string).where((s) => s.isNotEmpty).toList()
    : const [];

String _imageUrl(Object? image) {
  final sizes = _object(image);
  for (final size in ['large', 'medium']) {
    final value = _string(sizes[size]);
    if (value.isEmpty) continue;
    final uri = Uri.tryParse(value);
    if (uri != null &&
        uri.host.endsWith('.anilist.co') &&
        uri.path.endsWith('/default.jpg')) {
      continue;
    }
    return value;
  }
  return '';
}

String _mediaTitle(Object? title) {
  final titles = _object(title);
  return [
    titles['userPreferred'],
    titles['english'],
    titles['romaji'],
    titles['native'],
  ].map(_string).firstWhere((s) => s.isNotEmpty, orElse: () => '');
}

/// AniList dates may only provide the month/day or just the year.
class AniListDate {
  const AniListDate({this.year = 0, this.month = 0, this.day = 0});
  factory AniListDate.fromGraphQl(Object? raw) {
    final value = _object(raw);
    return AniListDate(
      year: _asInt(value['year']),
      month: _asInt(value['month']),
      day: _asInt(value['day']),
    );
  }

  final int year;
  final int month;
  final int day;

  bool get isNotEmpty => year > 0 || month > 0 || day > 0;

  String format({required bool chinese}) {
    if (chinese) {
      return [
        if (year > 0) '$year 年',
        if (month > 0) '$month 月',
        if (day > 0) '$day 日',
      ].join(' ');
    }
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final date = [
      if (month >= 1 && month <= 12) months[month - 1],
      if (day > 0) '$day',
    ].join(' ');
    return [
      if (date.isNotEmpty) date,
      if (year > 0) '$year',
    ].join(day > 0 ? ', ' : ' ');
  }
}

class AniListRanking {
  const AniListRanking({
    required this.position,
    required this.rated,
    this.year,
  });
  final int position;
  final bool rated;
  final int? year;

  String format({required bool chinese}) => chinese
      ? '${year ?? '历年'}${rated ? '评分' : '人气'} #$position'
      : '#$position ${rated ? 'Top rated' : 'Most popular'} · ${year ?? 'All time'}';
}

enum AniListKind {
  anime('动画', 'anime'),
  manga('漫画', 'manga'),
  character('角色', 'characters'),
  staff('声优与制作人员', 'staff'),
  studio('制作公司', 'studios'),
  user('用户', 'users');

  const AniListKind(this.label, this.collection);
  final String label;
  final String collection;
  String nameFor({required bool chinese}) => chinese
      ? label
      : switch (this) {
          anime => 'Anime',
          manga => 'Manga',
          character => 'Characters',
          staff => 'Staff',
          studio => 'Studios',
          user => 'Users',
        };
  bool get isMedia => this == anime || this == manga;
  bool get isPerson => this == character || this == staff;
  String get type => name.toUpperCase();
  String get mutationKey => '${name}Id';

  static AniListKind media(Object? apiType) =>
      apiType == 'MANGA' ? manga : anime;
}

typedef AniListKey = (AniListKind, int);

/// Lightweight identity for links, credits, search results and favourites.
/// IDs are only unique within their kind.
class AniListRef {
  const AniListRef({
    required this.kind,
    required this.id,
    required this.name,
    this.nativeName = '',
    this.imageUrl = '',
    this.subtitle = '',
    this.favourites,
    this.isFavourite = false,
    this.favouriteBlocked = false,
  });

  final AniListKind kind;
  final int id;
  final String name;
  final String nativeName;
  final String imageUrl;
  final String subtitle;
  final int? favourites;
  final bool isFavourite;
  final bool favouriteBlocked;

  AniListKey get key => (kind, id);
  String get siteUrl =>
      'https://anilist.co/${kind.name}/${kind == AniListKind.user ? Uri.encodeComponent(name) : id}';

  factory AniListRef.fromGraphQl(
    AniListKind kind,
    AniListJson node, {
    String? subtitle,
  }) {
    final names = _object(node['name']);
    final title = _object(node['title']);
    final id = _asInt(node['id']);
    final name = kind.isMedia
        ? _mediaTitle(title)
        : kind.isPerson
        ? [
            names['userPreferred'],
            names['full'],
            names['native'],
          ].map(_string).firstWhere((v) => v.isNotEmpty, orElse: () => '')
        : _string(node['name']);
    final image = kind.isMedia
        ? node['coverImage']
        : node['image'] ?? node['avatar'];
    final year = node['seasonYear'] ?? _object(node['startDate'])['year'];
    return AniListRef(
      kind: kind,
      id: id,
      name: name.isEmpty ? '#$id' : name,
      nativeName: _string(names['native'] ?? title['native']),
      imageUrl: _imageUrl(image),
      subtitle:
          subtitle ??
          (kind.isMedia
              ? [
                  if (year != null) '$year',
                  _string(node['format']),
                ].where((s) => s.isNotEmpty).join(' · ')
              : _string(node['languageV2'])),
      favourites: node['favourites'] is num ? _asInt(node['favourites']) : null,
      isFavourite: node['isFavourite'] == true,
      favouriteBlocked: node['isFavouriteBlocked'] == true,
    );
  }
}

class AniListPage<T> {
  const AniListPage(this.items, {this.hasNext = false});
  final List<T> items;
  final bool hasNext;

  factory AniListPage.parse(
    Object? value,
    String field,
    T Function(AniListJson) parse, {
    bool Function(AniListJson)? where,
  }) {
    final page = _object(value);
    return AniListPage([
      for (final node in _objects(page[field]))
        if (where == null || where(node)) parse(node),
    ], hasNext: _object(page['pageInfo'])['hasNextPage'] == true);
  }
}

class AniListCharacterItem {
  const AniListCharacterItem({
    required this.name,
    this.id = 0,
    this.nativeName = '',
    this.role = '',
    this.imageUrl = '',
    this.voiceActors = const [],
    String vaName = '',
  }) : _vaName = vaName;

  final int id;
  final String name;
  final String nativeName;
  final String role;
  final String imageUrl;
  final List<AniListRef> voiceActors;
  final String _vaName;

  String get vaName => voiceActors.firstOrNull?.name ?? _vaName;
  AniListRef get character => AniListRef(
    kind: AniListKind.character,
    id: id,
    name: name,
    nativeName: nativeName,
    imageUrl: imageUrl,
    subtitle: role,
  );

  factory AniListCharacterItem.fromEdge(AniListJson edge) {
    final ref = AniListRef.fromGraphQl(
      AniListKind.character,
      _object(edge['node']),
    );
    return AniListCharacterItem(
      id: ref.id,
      name: ref.name,
      nativeName: ref.nativeName,
      imageUrl: ref.imageUrl,
      role: _string(edge['role']),
      voiceActors: _refs(edge['voiceActors'], AniListKind.staff),
    );
  }
}

List<AniListRef> _refs(Object? value, AniListKind kind) => [
  for (final node in _objects(value))
    if (_asInt(node['id']) > 0) AniListRef.fromGraphQl(kind, node),
];

AniListRef _staffEdge(AniListJson edge) => AniListRef.fromGraphQl(
  AniListKind.staff,
  _object(edge['node']),
  subtitle: _string(edge['role']),
);

enum AniListCreditType {
  appearances('登场作品', 'media'),
  voice('配音角色', 'characterMedia'),
  production('参与制作', 'staffMedia'),
  studio('制作作品', 'media');

  const AniListCreditType(this.label, this.field);

  // Character.media and Staff.staffMedia accept a MediaType argument.
  bool get supportsMediaType => this == appearances || this == production;

  final String label;
  final String field;
  String nameFor({required bool chinese}) => chinese
      ? label
      : switch (this) {
          appearances => 'Appearances',
          voice => 'Voice roles',
          production => 'Staff credits',
          studio => 'Productions',
        };
}

typedef AniListRecommendation = ({
  AniListRef source,
  AniListRelatedItem target,
  bool blocked,
});

class AniListCredit {
  const AniListCredit({
    required this.media,
    this.characters = const [],
    this.voiceActors = const [],
    this.role = '',
  });

  final AniListRef media;
  final List<AniListRef> characters;
  final List<AniListRef> voiceActors;
  final String role;

  factory AniListCredit.fromEdge(AniListJson edge) {
    final node = _object(edge['node']);
    return AniListCredit(
      media: AniListRef.fromGraphQl(AniListKind.media(node['type']), node),
      characters: _refs(edge['characters'], AniListKind.character),
      voiceActors: _refs(edge['voiceActors'], AniListKind.staff),
      role: _string(edge['characterRole'] ?? edge['staffRole']),
    );
  }
}

class AniListProfile {
  const AniListProfile({
    required this.ref,
    this.description = '',
    this.facts = const {},
    this.englishFacts,
    this.aliases = const [],
    this.spoilerAliases = const [],
    this.hasVoiceRoles,
    this.hasProductionRoles,
  });
  final AniListRef ref;
  final String description;
  final Map<String, String> facts;
  final Map<String, String>? englishFacts;
  Map<String, String> factsFor({required bool chinese}) =>
      chinese ? facts : englishFacts ?? facts;
  final List<String> aliases;
  final List<String> spoilerAliases;
  final bool? hasVoiceRoles;
  final bool? hasProductionRoles;

  factory AniListProfile.fromGraphQl(AniListKind kind, AniListJson data) {
    bool? hasCredits(String name) {
      final edges = _object(data[name])['edges'];
      return edges is List ? edges.isNotEmpty : null;
    }

    final years = _strings(data['yearsActive']);
    final names = _object(data['name']);
    final height = _object(_object(data['height'])['initial'])['metric'];
    final gender = _string(data['gender']);
    Map<String, String> facts(bool chinese) {
      String label(String zh, String en) => chinese ? zh : en;
      final studio = data['isAnimationStudio'] == true;
      return <String, String>{
        if (kind == AniListKind.studio)
          label('类型', 'Type'): studio
              ? label('动画工作室', 'Animation studio')
              : label('出品公司', 'Production company'),
        label('生日', 'Birthday'): AniListDate.fromGraphQl(
          data['dateOfBirth'],
        ).format(chinese: chinese),
        label('逝世', 'Died'): AniListDate.fromGraphQl(
          data['dateOfDeath'],
        ).format(chinese: chinese),
        label('年龄', 'Age'): _string(data['age']),
        label('性别', 'Gender'): switch (gender) {
          'Female' => label('女', gender),
          'Male' => label('男', gender),
          _ => gender,
        },
        if (height != null) label('身高', 'Height'): '$height cm',
        label('血型', 'Blood type'): _string(data['bloodType']),
        label('家乡', 'Hometown'): _string(data['homeTown']),
        label('主要职业', 'Occupations'): _strings(
          data['primaryOccupations'],
        ).map((v) => aniListLabel(v, chinese: chinese)).join(' · '),
        if (years.isNotEmpty)
          label(
            '活跃时期',
            'Years active',
          ): '${years.first} – ${years.length > 1 ? years.last : label('至今', 'present')}',
      }..removeWhere((_, value) => value.isEmpty);
    }

    return AniListProfile(
      ref: AniListRef.fromGraphQl(kind, data),
      description: _string(data['description']),
      facts: facts(true),
      englishFacts: facts(false),
      aliases: _strings(names['alternative']),
      spoilerAliases: _strings(names['alternativeSpoiler']),
      hasVoiceRoles: hasCredits('characterMedia'),
      hasProductionRoles: hasCredits('staffMedia'),
    );
  }
}

class AniListMediaDetails {
  const AniListMediaDetails({
    this.staff = const [],
    this.descriptionHtml = '',
    this.companies = const [],
    this.externalLinks = const [],
    this.tags = const [],
    this.synonyms = const [],
    this.rankings = const [],
    this.startDate = const AniListDate(),
    this.endDate = const AniListDate(),
    this.chapters,
    this.volumes,
    this.hasMoreCharacters,
    this.hasMoreStaff,
    this.hasMoreRecommendations = false,
    this.favouriteBlocked = false,
    this.recommendationBlocked = false,
    this.reviewBlocked = false,
  });

  final List<AniListRef> staff;
  final String descriptionHtml;
  final List<AniListRef> companies;
  final List<({String site, String url})> externalLinks;
  final List<({String name, int rank, bool spoiler, String description})> tags;
  final List<String> synonyms;
  final List<AniListRanking> rankings;
  final AniListDate startDate;
  final AniListDate endDate;
  final int? chapters;
  final int? volumes;
  // A missing pageInfo cannot establish that a preview is complete.
  final bool? hasMoreCharacters;
  final bool? hasMoreStaff;
  final bool hasMoreRecommendations;
  final bool favouriteBlocked;
  final bool recommendationBlocked;
  final bool reviewBlocked;

  factory AniListMediaDetails.fromGraphQl(AniListJson data) {
    bool? hasNext(String key) {
      final value = _object(_object(data[key])['pageInfo'])['hasNextPage'];
      return value is bool ? value : null;
    }

    return AniListMediaDetails(
      descriptionHtml: _string(data['description']),
      staff: [
        for (final edge in _objects(_object(data['staff'])['edges']))
          if (_asInt(_object(edge['node'])['id']) > 0) _staffEdge(edge),
      ],
      companies: [
        for (final edge in _objects(_object(data['studios'])['edges']))
          if (_asInt(_object(edge['node'])['id']) > 0)
            AniListRef.fromGraphQl(
              AniListKind.studio,
              _object(edge['node']),
              subtitle: edge['isMain'] == true ? 'Animation' : 'Production',
            ),
      ],
      externalLinks: [
        for (final link in _objects(data['externalLinks']))
          if (link['isDisabled'] != true &&
              _string(link['url']).isNotEmpty &&
              _string(link['site']).isNotEmpty)
            (
              site: [
                _string(link['site']),
                _string(link['language']),
              ].where((s) => s.isNotEmpty).join(' · '),
              url: _string(link['url']),
            ),
      ],
      tags: [
        for (final tag in _objects(data['tags']))
          if (tag['isAdult'] != true && _string(tag['name']).isNotEmpty)
            (
              name: _string(tag['name']),
              rank: _asInt(tag['rank']),
              spoiler:
                  tag['isMediaSpoiler'] == true ||
                  tag['isGeneralSpoiler'] == true,
              description: _string(tag['description']),
            ),
      ],
      rankings: [
        for (final rank in _objects(data['rankings']))
          if (rank['rank'] != null &&
              rank['season'] == null &&
              (rank['allTime'] == true || rank['year'] != null))
            AniListRanking(
              position: _asInt(rank['rank']),
              rated: rank['type'] == 'RATED',
              year: rank['allTime'] == true ? null : _asInt(rank['year']),
            ),
      ],
      synonyms: _strings(data['synonyms']),
      startDate: AniListDate.fromGraphQl(data['startDate']),
      endDate: AniListDate.fromGraphQl(data['endDate']),
      chapters: data['chapters'] as int?,
      volumes: data['volumes'] as int?,
      hasMoreCharacters: hasNext('characters'),
      hasMoreStaff: hasNext('staff'),
      hasMoreRecommendations: hasNext('recommendations') ?? false,
      favouriteBlocked: data['isFavouriteBlocked'] == true,
      recommendationBlocked: data['isRecommendationBlocked'] == true,
      reviewBlocked: data['isReviewBlocked'] == true,
    );
  }
}

class AniListDistributions {
  const AniListDistributions({required this.scores, required this.statuses});
  final Map<int, int> scores;
  final Map<String, int> statuses;
  factory AniListDistributions.fromGraphQl(AniListJson data) =>
      AniListDistributions(
        scores: {
          for (final row in _objects(data['scoreDistribution']))
            _asInt(row['score']): _asInt(row['amount']),
        },
        statuses: {
          for (final row in _objects(data['statusDistribution']))
            _string(row['status']): _asInt(row['amount']),
        },
      );
}

const aniListVoiceLanguages = {
  'JAPANESE': '日语',
  'ENGLISH': '英语',
  'KOREAN': '韩语',
  'SPANISH': '西班牙语',
  'FRENCH': '法语',
  'GERMAN': '德语',
  'PORTUGUESE': '葡萄牙语',
  'ITALIAN': '意大利语',
  'HEBREW': '希伯来语',
  'HUNGARIAN': '匈牙利语',
};

const aniListGenres = {
  'Action': '动作',
  'Adventure': '冒险',
  'Comedy': '喜剧',
  'Drama': '剧情',
  'Fantasy': '奇幻',
  'Horror': '恐怖',
  'Mahou Shoujo': '魔法少女',
  'Mecha': '机甲',
  'Music': '音乐',
  'Mystery': '悬疑',
  'Psychological': '心理',
  'Romance': '恋爱',
  'Sci-Fi': '科幻',
  'Slice of Life': '日常',
  'Sports': '运动',
  'Supernatural': '超自然',
  'Thriller': '惊悚',
};

/// Only format API metadata. Usernames, titles and posts are kept verbatim.
String aniListLabel(String value, {required bool chinese}) {
  if (value.contains(' · ')) {
    return value
        .split(' · ')
        .map((part) => aniListLabel(part, chinese: chinese))
        .join(' · ');
  }
  if (!chinese) {
    if (value.length < 2 ||
        value.toUpperCase() != value ||
        const {'TV', 'OVA', 'ONA', 'CGI', '3D', '2D'}.contains(value)) {
      return value;
    }
    return const {
          'TV_SHORT': 'TV short',
          'NOT_YET_RELEASED': 'Not yet released',
          'SPIN_OFF': 'Spin-off',
          'ONE_SHOT': 'One-shot',
          'RELEASING': 'Releasing',
        }[value] ??
        value[0] + value.substring(1).toLowerCase().replaceAll('_', ' ');
  }
  return aniListGenres[value] ??
      aniListVoiceLanguages[value] ??
      const {
        'Animation': '动画制作',
        'Production': '出品',
        'MAIN': '主角',
        'SUPPORTING': '配角',
        'BACKGROUND': '背景角色',
        'FINISHED': '已完结',
        'RELEASING': '连载中',
        'NOT_YET_RELEASED': '未开播',
        'CANCELLED': '已取消',
        'HIATUS': '暂停中',
        'WINTER': '冬季',
        'SPRING': '春季',
        'SUMMER': '夏季',
        'FALL': '秋季',
        'MOVIE': '剧场版',
        'TV_SHORT': '短篇动画',
        'SPECIAL': '特别篇',
        'MUSIC': '音乐',
        'NOVEL': '小说',
        'ONE_SHOT': '短篇漫画',
        'MANGA': '漫画',
        'ORIGINAL': '原创',
        'LIGHT_NOVEL': '轻小说',
        'VISUAL_NOVEL': '视觉小说',
        'VIDEO_GAME': '游戏',
        'WEB_NOVEL': '网络小说',
        'ADAPTATION': '改编',
        'PREQUEL': '前作',
        'SEQUEL': '续作',
        'PARENT': '本篇',
        'SIDE_STORY': '外传',
        'CHARACTER': '角色相关',
        'SUMMARY': '总集篇',
        'ALTERNATIVE': '其他版本',
        'SPIN_OFF': '衍生',
        'OTHER': '其他',
        'SOURCE': '原作',
        'COMPILATION': '合集',
        'CONTAINS': '收录',
        'Japanese': '日语',
        'English': '英语',
        'Korean': '韩语',
        'Spanish': '西班牙语',
        'French': '法语',
        'German': '德语',
        'Italian': '意大利语',
        'Portuguese': '葡萄牙语',
        'Hebrew': '希伯来语',
        'Hungarian': '匈牙利语',
        'Voice Actor': '配音演员',
        'Director': '导演',
        'Episode Director': '分集导演',
        'Series Composition': '系列构成',
        'Original Creator': '原作',
        'Story': '原作',
        'Art': '作画',
        'Story & Art': '编绘',
        'Character Design': '角色设计',
        'Animation Director': '作画监督',
        'Chief Animation Director': '总作画监督',
        'Sound Director': '音响监督',
        'Original Character Design': '角色原案',
        'Key Animation': '原画',
        'Music': '音乐',
        'Producer': '制片人',
        'Storyboard': '分镜',
        'Script': '剧本',
        'Art Director': '美术监督',
        'Color Design': '色彩设计',
        'Editing': '剪辑',
        'Director of Photography': '摄影监督',
      }[value] ??
      value.replaceAll('_', ' ');
}
