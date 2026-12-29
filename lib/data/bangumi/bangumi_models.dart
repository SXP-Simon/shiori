// Bangumi v0, the legacy calendar, and the public web views do not use
// identical keys. Normalize them once, including when replaying cached data.
typedef BangumiJson = Map<String, dynamic>;

String _s(Object? value) => value is String ? value.trim() : '';
int _i(Object? value) => value is num && value.isFinite ? value.toInt() : 0;
double _d(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : 0;
BangumiJson _map(Object? value) => value is BangumiJson ? value : const {};
Iterable<Object?> _list(Object? value) => value is List ? value : const [];
List<String> _strings(Object? value) => [
  for (final x in _list(value))
    if (_s(x).isNotEmpty) _s(x),
];
int _timestamp(Object? value) {
  if (value is num) return _i(value);
  return (DateTime.tryParse(_s(value))?.millisecondsSinceEpoch ?? 0) ~/ 1000;
}

String _image(Object? input) {
  final images = _map(input);
  for (final raw in [
    images['large'],
    images['medium'],
    images['common'],
    images['small'],
    images['grid'],
    input,
  ]) {
    final text = _s(raw);
    if (text.isEmpty) continue;
    final uri = Uri.tryParse(text.startsWith('//') ? 'https:$text' : text);
    if (uri != null &&
        {'http', 'https'}.contains(uri.scheme) &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        uri.path.isNotEmpty &&
        {'lain.bgm.tv', 'bgm.tv', 'bangumi.tv', 'chii.in'}.contains(uri.host)) {
      return uri.replace(scheme: 'https').toString();
    }
  }
  return '';
}

List<String> _values(Object? value) => value is List
    ? [
        for (final v in value)
          if (v is String || _s(_map(v)['v']).isNotEmpty)
            v is String ? _s(v) : _s(_map(v)['v']),
      ]
    : [_s(value)];

Map<String, String> _info(BangumiJson json) {
  final info = <String, String>{};
  for (final e in _map(json['info']).entries) {
    if (_s(e.value).isNotEmpty) info[e.key] = _s(e.value);
  }
  for (final item in _list(json['infobox']).whereType<BangumiJson>()) {
    final key = _s(item['key']);
    final value = _values(
      item['value'] ?? item['values'],
    ).where((v) => v.isNotEmpty).join('、');
    if (key.isEmpty || value.isEmpty) continue;
    info.update(key, (v) => '$v、$value', ifAbsent: () => value);
  }
  return info;
}

class BangumiPage<T> {
  const BangumiPage({
    this.items = const [],
    this.offset = 0,
    this.limit = 20,
    this.total = 0,
    this.maximumOffset,
  });
  final List<T> items;
  final int offset, limit, total;
  final int? maximumOffset;
  // The service paginates before removing unavailable rows. Moving by the
  // response limit avoids revisiting the same filtered records.
  int get nextOffset => offset + limit;
  bool get hasMore =>
      limit > 0 &&
      nextOffset < total &&
      (maximumOffset == null || nextOffset <= maximumOffset!);
}

int _positiveInt(Object? value) =>
    value is int && value > 0 && value <= 0x7fffffff
    ? value
    : value is num &&
          value.isFinite &&
          value > 0 &&
          value <= 0x7fffffff &&
          value == value.truncateToDouble()
    ? value.toInt()
    : 0;

int _parseVolumes(Object? raw, String? infoboxValue, {required int type}) {
  final direct = _positiveInt(raw);
  if (direct > 0) return direct;
  if (raw != null && raw != 0) return 0;
  if (type != 1 || infoboxValue == null || infoboxValue.isEmpty) return 0;
  final match = RegExp(
    r'^(?:全|共)?\s*([0-9]+)\s*(?:卷|册)?$',
  ).firstMatch(infoboxValue.trim());
  if (match == null) return 0;
  final parsed = int.tryParse(match.group(1)!);
  if (parsed == null || parsed <= 0 || parsed > 0x7fffffff) return 0;
  return parsed;
}

class BangumiSubject {
  const BangumiSubject({
    required this.id,
    this.name = '',
    this.nameCn = '',
    this.type = 2,
    this.date = '',
    this.coverUrl = '',
    this.summary = '',
    this.platform = '',
    this.eps = 0,
    this.totalEpisodes = 0,
    this.volumes = 0,
    this.rank = 0,
    this.score = 0,
    this.votes = 0,
    this.popularity = 0,
    this.relation = '',
    this.tags = const [],
    this.metaTags = const [],
    this.aliases = const [],
    this.info = const {},
    this.ratings = const {},
    this.collection = const {},
    this.nsfw = false,
    this.locked = false,
  });
  final int id, type, eps, totalEpisodes, volumes, rank, votes, popularity;
  final String name, nameCn, date, coverUrl, summary, platform, relation;
  final double score;
  final List<String> tags, metaTags, aliases;
  final Map<String, String> info;
  final Map<int, int> ratings;
  final Map<String, int> collection;
  final bool nsfw, locked;

  String get title => nameCn.isNotEmpty ? nameCn : name;
  String get siteUrl => 'https://bgm.tv/subject/$id';
  // eps is the advertised number of main episodes. total_episodes can
  // include trailers, specials and OP/ED entries.
  int get episodeCount => eps > 0 ? eps : totalEpisodes;
  int get year => date.length < 4 ? 0 : int.tryParse(date.substring(0, 4)) ?? 0;

  factory BangumiSubject.fromJson(BangumiJson json) {
    final rating = _map(json['rating']);
    final counts = rating['count'];
    const labels = {
      '1': 'wish',
      '2': 'collect',
      '3': 'doing',
      '4': 'on_hold',
      '5': 'dropped',
    };
    final collection = _map(
      json['collection'],
    ).map((k, v) => MapEntry(labels[k] ?? k, _i(v)));
    final info = _info(json);
    const aliasKeys = {'别名', '中文名', '简体中文名', '繁体中文名', '其他名称'};
    final aliases = <String>{
      ..._strings(json['aliases']),
      for (final item in _list(json['infobox']).whereType<BangumiJson>())
        if (aliasKeys.contains(item['key']))
          ..._values(item['value'] ?? item['values']),
    }..remove('');
    final platform = json['platform'];
    final type = _i(json['type'] ?? 2);
    return BangumiSubject(
      id: _i(json['id']),
      type: type,
      name: _s(json['name']),
      nameCn: _s(json['name_cn'] ?? json['nameCN'] ?? info['中文名']),
      summary: _s(json['summary'] ?? json['short_summary'] ?? json['info']),
      date: _s(
        json['date'] ?? json['air_date'] ?? _map(json['airtime'])['date'],
      ),
      coverUrl: _image(json['images'] ?? json['image']),
      platform: _s(
        _map(platform)['typeCN'] ?? _map(platform)['type'] ?? platform,
      ),
      eps: _i(json['eps']),
      totalEpisodes: _i(json['total_episodes']),
      volumes: _parseVolumes(json['volumes'], info['卷数'], type: type),
      relation: _s(json['relation'] ?? json['staff']),
      rank: _i(rating['rank'] ?? json['rank']),
      score: _d(rating['score'] ?? json['score']),
      votes: _i(rating['total']),
      popularity: _i(
        json['collection_total'] ??
            collection.values.fold<int>(0, (a, b) => a + b),
      ),
      tags: [
        for (final item in _list(json['tags']))
          if (_s(_map(item)['name'] ?? item).isNotEmpty)
            _s(_map(item)['name'] ?? item),
      ],
      metaTags: _strings(json['meta_tags'] ?? json['metaTags']),
      aliases: aliases.toList(),
      info: info,
      ratings: {
        for (int i = 1; i <= 10; i++)
          if (counts is List && counts.length >= i)
            i: _i(counts[i - 1])
          else if (_map(counts).containsKey('$i'))
            i: _i(_map(counts)['$i']),
      },
      collection: collection,
      nsfw: json['nsfw'] == true,
      locked: json['locked'] == true,
    );
  }

  BangumiJson toJson() => {
    'id': id,
    'type': type,
    'name': name,
    'name_cn': nameCn,
    'date': date,
    'image': coverUrl,
    'summary': summary,
    'platform': platform,
    'eps': eps,
    'total_episodes': totalEpisodes,
    if (volumes > 0) 'volumes': volumes,
    'relation': relation,
    'rating': {
      'rank': rank,
      'score': score,
      'total': votes,
      'count': ratings.map((k, v) => MapEntry('$k', v)),
    },
    'collection': collection,
    'collection_total': popularity,
    'tags': tags,
    'meta_tags': metaTags,
    'aliases': aliases,
    'info': info,
    if (nsfw) 'nsfw': true,
    if (locked) 'locked': true,
  };
}

class BangumiEpisode {
  const BangumiEpisode({
    required this.id,
    this.subjectId = 0,
    this.type = 0,
    this.name = '',
    this.nameCn = '',
    this.sort = 0,
    this.ep = 0,
    this.airdate = '',
    this.duration = '',
    this.description = '',
    this.comments = 0,
    this.durationSeconds = 0,
  });
  final int id, subjectId, type, comments, durationSeconds;
  final double sort, ep;
  final String name, nameCn, airdate, duration, description;

  bool get isMain => type == 0;
  double get number => isMain && ep > 0 ? ep : sort;
  String get title => nameCn.isNotEmpty ? nameCn : name;
  String get siteUrl => 'https://bgm.tv/ep/$id';

  factory BangumiEpisode.fromJson(BangumiJson json, {int? subjectId}) =>
      BangumiEpisode(
        id: _i(json['id']),
        subjectId: _i(json['subject_id'] ?? subjectId),
        type: _i(json['type']),
        name: _s(json['name']),
        nameCn: _s(json['name_cn']),
        sort: _d(json['sort']),
        ep: _d(json['ep']),
        airdate: _s(json['airdate']),
        duration: _s(json['duration']),
        description: _s(json['desc']),
        comments: _i(json['comment']),
        durationSeconds: _i(json['duration_seconds']),
      );

  BangumiJson toJson() => {
    'id': id,
    'type': type,
    'subject_id': subjectId,
    'name': name,
    'name_cn': nameCn,
    'sort': sort,
    'ep': ep,
    'airdate': airdate,
    'duration': duration,
    'desc': description,
    'comment': comments,
    'duration_seconds': durationSeconds,
  };
}

class BangumiPerson {
  const BangumiPerson({
    required this.id,
    this.isCharacter = false,
    this.name = '',
    this.nameCn = '',
    this.imageUrl = '',
    this.summary = '',
    this.relation = '',
    this.career = const [],
    this.info = const {},
    this.actors = const [],
    this.subjectId = 0,
    this.subjectTitle = '',
    this.comments = 0,
    this.favorites = 0,
  });
  final int id, subjectId, comments, favorites;
  final String name, nameCn, imageUrl, summary, relation, subjectTitle;
  final bool isCharacter;
  final List<String> career;
  final Map<String, String> info;
  final List<BangumiPerson> actors;
  String get title => nameCn.isNotEmpty ? nameCn : name;
  String get siteUrl =>
      'https://bgm.tv/${isCharacter ? 'character' : 'person'}/$id';

  factory BangumiPerson.fromJson(
    BangumiJson json, {
    required bool isCharacter,
  }) {
    final info = _info(json);
    final stats = _map(json['stat']);
    final linkedTitle = _s(json['subject_name_cn']);
    return BangumiPerson(
      id: _i(json['id']),
      isCharacter: isCharacter,
      name: _s(json['name']),
      nameCn: _s(
        json['name_cn'] ?? json['nameCN'] ?? info['简体中文名'] ?? info['中文名'],
      ),
      imageUrl: _image(json['images'] ?? json['image']),
      summary: _s(json['summary'] ?? json['short_summary']),
      relation: _s(json['relation'] ?? json['staff']),
      career: _strings(json['career']),
      info: info,
      actors: [
        if (isCharacter)
          for (final node in _list(json['actors']).whereType<BangumiJson>())
            if (_i(node['id']) > 0)
              BangumiPerson.fromJson(node, isCharacter: false),
      ],
      subjectId: _i(json['subject_id']),
      subjectTitle: linkedTitle.isNotEmpty
          ? linkedTitle
          : _s(json['subject_name']),
      comments: _i(stats['comments']),
      favorites: _i(stats['collects']),
    );
  }
}

class BangumiUser {
  const BangumiUser({
    required this.id,
    this.username = '',
    this.nickname = '',
    this.avatarUrl = '',
    this.sign = '',
  });
  final int id;
  final String username, nickname, avatarUrl, sign;
  String get displayName => nickname.isNotEmpty ? nickname : username;
  String get siteUrl => 'https://bgm.tv/user/${Uri.encodeComponent(username)}';
  factory BangumiUser.fromJson(BangumiJson json) => BangumiUser(
    id: _i(json['id']),
    username: _s(json['username']),
    nickname: _s(json['nickname']),
    avatarUrl: _image(json['avatar']),
    sign: _s(json['sign']),
  );
  BangumiJson toJson() => {
    'id': id,
    'username': username,
    'nickname': nickname,
    'avatar': avatarUrl,
    'sign': sign,
  };
}

enum BangumiStatus {
  wish(1),
  completed(2),
  watching(3),
  onHold(4),
  dropped(5);

  const BangumiStatus(this.code);
  final int code;
  static BangumiStatus? parse(Object? code) =>
      values.where((e) => e.code == code).firstOrNull;
}

enum BangumiEpisodeState {
  none(0),
  wish(1),
  watched(2),
  dropped(3);

  const BangumiEpisodeState(this.code);
  final int code;
  static BangumiEpisodeState? parse(Object? code) =>
      values.where((e) => e.code == code).firstOrNull;
}

class BangumiEntry {
  const BangumiEntry({
    required this.subject,
    this.status = BangumiStatus.watching,
    this.rate = 0,
    this.progress = 0,
    this.volStatus = 0,
    this.hasEpStatus = true,
    this.hasVolStatus = true,
    this.comment = '',
    this.isPrivate = false,
    this.tags = const [],
    this.updatedAt = 0,
  });
  final BangumiSubject subject;
  final BangumiStatus status;
  final int rate, progress, volStatus, updatedAt;
  final bool hasEpStatus, hasVolStatus;
  final String comment;
  final bool isPrivate;
  final List<String> tags;
  int get subjectId => subject.id;

  factory BangumiEntry.fromJson(BangumiJson json) {
    final node = _map(json['subject']);
    final subject = BangumiSubject.fromJson(node);
    final status = BangumiStatus.parse(json['type']);
    if (subject.id <= 0 ||
        (json['subject_id'] != null && json['subject_id'] != subject.id) ||
        status == null) {
      throw const FormatException('Invalid Bangumi collection record');
    }
    final rawVol = _i(json['vol_status']);
    return BangumiEntry(
      subject: subject,
      status: status,
      rate: _i(json['rate']),
      progress: _i(json['ep_status']),
      volStatus: rawVol > 0 ? rawVol : 0,
      hasEpStatus: json.containsKey('ep_status') && json['ep_status'] != null,
      hasVolStatus:
          json.containsKey('vol_status') && json['vol_status'] != null,
      comment: _s(json['comment']),
      isPrivate: json['private'] == true,
      tags: _strings(json['tags']),
      updatedAt: _timestamp(json['updated_at']),
    );
  }

  BangumiEntry copyWith({
    BangumiSubject? subject,
    BangumiStatus? status,
    int? rate,
    int? progress,
    int? volStatus,
    bool? hasEpStatus,
    bool? hasVolStatus,
    int? updatedAt,
    String? comment,
    bool? isPrivate,
    List<String>? tags,
  }) => BangumiEntry(
    subject: subject ?? this.subject,
    status: status ?? this.status,
    rate: rate ?? this.rate,
    progress: progress ?? this.progress,
    volStatus: volStatus ?? this.volStatus,
    hasEpStatus: hasEpStatus ?? (progress != null ? true : this.hasEpStatus),
    hasVolStatus:
        hasVolStatus ?? (volStatus != null ? true : this.hasVolStatus),
    comment: comment ?? this.comment,
    isPrivate: isPrivate ?? this.isPrivate,
    tags: tags ?? this.tags,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  BangumiJson toJson() => {
    'subject': subject.toJson(),
    'subject_id': subjectId,
    'type': status.code,
    'rate': rate,
    'ep_status': progress,
    if (volStatus > 0 || subject.type == 1) 'vol_status': volStatus,
    'comment': comment,
    'private': isPrivate,
    'tags': tags,
    'updated_at': updatedAt,
  };
}

class BangumiPost {
  const BangumiPost({
    required this.id,
    required this.user,
    required this.siteUrl,
    this.title = '',
    this.content = '',
    this.createdAt = 0,
    this.replies = 0,
    this.hasRelated = false,
    this.subject,
    this.group,
    this.rate = 0,
    this.children = const [],
  });
  final int id, createdAt, replies, rate;
  final bool hasRelated;
  final BangumiSubject? subject;
  final BangumiGroup? group;
  final BangumiUser user;
  final String title, content, siteUrl;
  final List<BangumiPost> children;

  factory BangumiPost.fromJson(
    BangumiJson json, {
    required String siteUrl,
    bool topic = false,
    BangumiGroup? group,
    bool Function(BangumiJson)? allowReply,
  }) {
    final entry = _map(json['entry']);
    final source = entry.isNotEmpty ? entry : json;
    final children = [
      for (final reply in _list(json['replies']).whereType<BangumiJson>())
        if (_i(reply['id']) > 0 &&
            _i(reply['state']) == 0 &&
            (allowReply == null || allowReply(reply)))
          BangumiPost.fromJson(
            reply,
            siteUrl: '${siteUrl.split('#').first}#post_${reply['id']}',
            allowReply: allowReply,
          ),
    ];
    final first =
        topic &&
            children.isNotEmpty &&
            json['creatorID'] == children.first.user.id &&
            json['createdAt'] == children.first.createdAt
        ? children.first
        : null;
    return BangumiPost(
      id: _i(source['id']),
      user: BangumiUser.fromJson(_map(json['user'] ?? json['creator'])),
      title: _s(source['title']),
      content:
          first?.content ??
          _s(source['content'] ?? source['comment'] ?? source['summary']),
      rate: _i(source['rate']),
      createdAt: _timestamp(source['createdAt'] ?? source['updatedAt']),
      replies: _i(
        source['replyCount'] ??
            (source['replies'] is num ? source['replies'] : children.length),
      ),
      siteUrl: siteUrl,
      group: group,
      hasRelated: _i(source['related']) > 0,
      subject: topic && group == null && json['subject'] is BangumiJson
          ? BangumiSubject.fromJson(_map(json['subject']))
          : null,
      children: first == null
          ? children
          : [...first.children, ...children.skip(1)],
    );
  }
}

// A category's mandatory visibility flags are also checked separately.
bool bgmPublicRecord(BangumiJson data) =>
    !data.containsKey('privacy') &&
    (!data.containsKey('public') || data['public'] == true) &&
    (!data.containsKey('display') || data['display'] == 1) &&
    (!data.containsKey('state') || data['state'] == 0) &&
    !const [
      'private',
      'hidden',
      'nsfw',
      'locked',
      'lock',
      'ban',
      'deleted',
    ].any((key) => data.containsKey(key) && data[key] != false);

/// Only accessible groups with explicit safe-for-work metadata can be opened.
class BangumiGroup {
  const BangumiGroup._(
    this.id,
    this.name,
    this.title,
    this.iconUrl,
    this.description,
    this.members,
    this.topics,
  );
  final int id, members, topics;
  final String name, title, iconUrl, description;
  String get siteUrl => 'https://bgm.tv/group/$name';
  static bool validName(String name) =>
      RegExp(r'^[a-zA-Z0-9_][-a-zA-Z0-9_]{0,63}$').hasMatch(name);
  static BangumiGroup? parse(BangumiJson json) {
    final name = _s(json['name']);
    final title = _s(json['title']);
    final id = _i(json['id']);
    if (id <= 0 ||
        title.isEmpty ||
        !validName(name) ||
        json['nsfw'] != false ||
        json['accessible'] != true ||
        !bgmPublicRecord(json)) {
      return null;
    }
    return BangumiGroup._(
      id,
      name,
      title,
      _image(json['icon']),
      _s(json['description']),
      _i(json['members']),
      _i(json['topics']),
    );
  }
}

/// A public entry, with only the linked objects that we could verify.
/// The timeline payload is deliberately not persisted or reused as a profile.
class BangumiActivity {
  const BangumiActivity._(
    this.post,
    this.category,
    this.type,
    this.subjects,
    this.groups,
    this.people,
    this.index,
    this.blog,
    this.progress,
  );

  final BangumiPost post;
  final int category, type;
  final num? progress;
  final List<BangumiSubject> subjects;
  final List<BangumiGroup> groups;
  final List<BangumiPerson> people;
  final BangumiIndex? index;
  final BangumiPost? blog;

  static BangumiActivity? parse(
    BangumiJson data,
    BangumiUser owner,
    Map<int, BangumiJson> interests,
  ) {
    final id = _i(data['id']);
    final category = _i(data['cat']);
    final type = _i(data['type']);
    if (id <= 0 ||
        owner.id <= 0 ||
        data['uid'] != owner.id ||
        data['type'] is! int ||
        !bgmPublicRecord(data)) {
      return null;
    }
    final memo = _map(data['memo']);
    if (!bgmPublicRecord(memo)) return null;
    final subjects = <BangumiSubject>[];
    final groups = <BangumiGroup>[];
    final people = <BangumiPerson>[];
    BangumiIndex? index;
    BangumiPost? blog;
    String body = '';
    int rate = 0;
    num? progress;

    BangumiSubject? subject(Object? value) {
      final raw = _map(value);
      if (raw['nsfw'] != false ||
          raw['locked'] != false ||
          !bgmPublicRecord(raw)) {
        return null;
      }
      final parsed = BangumiSubject.fromJson(raw);
      if (parsed.id <= 0 || parsed.title.isEmpty) return null;
      return parsed;
    }

    switch (category) {
      case 1 when type == 3 || type == 4:
        final daily = _map(memo['daily']);
        if (!bgmPublicRecord(daily)) return null;
        groups.addAll(
          _list(
            daily['groups'],
          ).whereType<BangumiJson>().map(BangumiGroup.parse).nonNulls,
        );
        if (groups.isEmpty) return null;
      case 2:
        final wiki = _map(memo['wiki']);
        final item = subject(wiki['subject']);
        if (!bgmPublicRecord(wiki) || item == null) return null;
        subjects.add(item);
      case 3 when type >= 1 && type <= 14:
        final rows = _list(memo['subject']);
        for (final raw in rows.whereType<BangumiJson>()) {
          final item = subject(raw['subject']);
          final current = interests[item?.id];
          if (item == null ||
              !bgmPublicRecord(raw) ||
              current == null ||
              current['id'] != raw['collectID']) {
            continue;
          }
          subjects.add(item);
          // Never expose a historical note that the author has since edited.
          if (rows.length == 1) {
            if (raw['comment'] == current['comment']) body = _s(raw['comment']);
            if (raw['rate'] == current['rate']) rate = _i(raw['rate']);
          }
        }
        if (subjects.isEmpty || rows.length != subjects.length) return null;
      case 4 when type >= 0 && type <= 3:
        final update = _map(memo['progress']);
        final raw = _map(update[type == 0 ? 'batch' : 'single']);
        final item = subject(raw['subject']);
        if (!bgmPublicRecord(update) ||
            !bgmPublicRecord(raw) ||
            item == null ||
            !interests.containsKey(item.id)) {
          return null;
        }
        if (type == 0) {
          progress = _i(raw['epsUpdate']);
        } else {
          final episode = _map(raw['episode']);
          if (!bgmPublicRecord(episode) || episode['subjectID'] != item.id) {
            return null;
          }
          if (episode['type'] == 0) progress = _d(episode['sort']);
        }
        subjects.add(item);
      case 5 when type == 1:
        final status = _map(memo['status']);
        body = _s(status['tsukkomi']);
        if (!bgmPublicRecord(status) || body.isEmpty) return null;
      case 6:
        final raw = _map(memo['blog']);
        if (raw['public'] != true ||
            raw['uid'] != owner.id ||
            !bgmPublicRecord(raw) ||
            _i(raw['id']) <= 0 ||
            _s(raw['title']).isEmpty) {
          return null;
        }
        blog = BangumiPost.fromJson(
          raw,
          siteUrl: 'https://bgm.tv/blog/${raw['id']}',
        );
      case 7:
        final raw = _map(memo['index']);
        if (raw['private'] != false ||
            raw['uid'] != owner.id ||
            !bgmPublicRecord(raw) ||
            _i(raw['id']) <= 0 ||
            _s(raw['title']).isEmpty) {
          return null;
        }
        index = BangumiIndex.fromJson(raw, author: owner);
      case 8 when type == 0 || type == 1:
        final raw = _map(memo['mono']);
        if (!bgmPublicRecord(raw)) return null;
        for (final key in ['characters', 'persons']) {
          for (final v in _list(raw[key]).whereType<BangumiJson>()) {
            if (!bgmPublicRecord(v) ||
                v['nsfw'] != false ||
                v['lock'] != false ||
                _i(v['id']) <= 0 ||
                _s(v['name']).isEmpty) {
              continue;
            }
            people.add(
              BangumiPerson.fromJson({
                ...v,
                'name_cn': v['nameCN'],
              }, isCharacter: key == 'characters'),
            );
          }
        }
        if (people.isEmpty) return null;
      default:
        return null;
    }
    final post = BangumiPost(
      id: id,
      user: owner,
      siteUrl: '${owner.siteUrl}/timeline/status/$id',
      content: body,
      createdAt: _timestamp(data['createdAt']),
      replies: _i(data['replies']),
      rate: rate,
    );
    return BangumiActivity._(
      post,
      category,
      type,
      subjects,
      groups,
      people,
      index,
      blog,
      progress,
    );
  }
}

/// Profile counts are the public totals returned by Bangumi. Do not infer
/// them by counting a single page of collections.
class BangumiProfile {
  const BangumiProfile({
    required this.user,
    this.joinedAt = 0,
    this.location = '',
    this.bio = '',
    this.counts = const {},
    this.characterCount,
    this.personCount,
    this.friendCount,
    this.blogCount,
    this.indexCount,
    this.savedCount,
  });
  final BangumiUser user;
  final int joinedAt;
  final String location, bio;
  final Map<int, Map<BangumiStatus, int>> counts;
  final int? characterCount,
      personCount,
      friendCount,
      blogCount,
      indexCount,
      savedCount;

  int? total(int type) => counts[type]?.values.fold<int>(0, (a, b) => a + b);

  factory BangumiProfile.fromJson(BangumiJson json) {
    final stats = _map(json['stats']);
    final counts = _map(stats['subject']);
    final mono = _map(stats['mono']);
    final index = _map(stats['index']);
    int? count(Object? v) => v is num && v >= 0 ? _i(v) : null;
    return BangumiProfile(
      user: BangumiUser.fromJson(json),
      joinedAt: _timestamp(json['joinedAt']),
      location: _s(json['location']),
      bio: _s(json['bio']),
      counts: {
        for (final type in [2, 1, 3, 4, 6])
          if (counts['$type'] is BangumiJson)
            type: {
              for (final state in BangumiStatus.values)
                state: _i(_map(counts['$type'])['${state.code}']),
            },
      },
      characterCount: count(mono['character']),
      personCount: count(mono['person']),
      friendCount: count(stats['friend']),
      blogCount: count(stats['blog']),
      indexCount: count(index['create']),
      savedCount: count(index['collect']),
    );
  }
}

class BangumiIndex {
  const BangumiIndex({
    required this.id,
    required this.title,
    required this.creator,
    this.description = '',
    this.total = 0,
    this.updatedAt = 0,
    this.collects = 0,
    this.visible = true,
  });
  final int id, total, updatedAt, collects;
  final String title, description;
  final BangumiUser creator;
  final bool visible;
  String get siteUrl => 'https://bgm.tv/index/$id';
  // v0 publishes a username only. When a numeric ID is also present it must
  // agree. The session verifies the numeric owner again before each write.
  bool ownedBy(BangumiUser? viewer) =>
      visible &&
      viewer != null &&
      viewer.id > 0 &&
      viewer.username.isNotEmpty &&
      creator.username == viewer.username &&
      (creator.id == 0 || creator.id == viewer.id);

  factory BangumiIndex.fromJson(
    BangumiJson json, {
    BangumiUser? author,
  }) => BangumiIndex(
    id: _i(json['id']),
    // Keep original whitespace, particularly in multiline notes and BBCode.
    title: json['title'] is String ? json['title'] as String : '',
    description: json['desc'] is String ? json['desc'] as String : '',
    creator:
        author ?? BangumiUser.fromJson(_map(json['creator'] ?? json['user'])),
    total: _i(json['total']),
    updatedAt: _timestamp(json['updated_at'] ?? json['updatedAt']),
    collects: _i(_map(json['stat'])['collects'] ?? json['collects']),
    visible:
        json['private'] != true && json['nsfw'] != true && json['ban'] != true,
  );
}

class BangumiIndexItem {
  const BangumiIndexItem(this.subject, this.comment, {this.addedAt = 0});
  final BangumiSubject subject;
  final String comment;
  final int addedAt;
  factory BangumiIndexItem.fromJson(BangumiJson json) => BangumiIndexItem(
    BangumiSubject.fromJson(json),
    json['comment'] is String ? json['comment'] as String : '',
    addedAt: _timestamp(json['added_at']),
  );
}

/// v0 hides the row identifier and sort value. Keep the exact row that the
/// user reviewed, even if someone removes and re-adds the same subject.
typedef BangumiIndexRow = ({
  int indexId,
  int rowId,
  int sort,
  String award,
  BangumiIndexItem item,
});

enum BangumiIndexAction {
  create,
  add,
  save,
  remove,
  update,
  editItem,
  removeItem,
}

/// Explicit one-shot website actions. Unlike collection edits, these are
/// never processed by the offline synchronization queue.
class BangumiIndexEdit {
  const BangumiIndexEdit.create(this.title, this.description)
    : action = BangumiIndexAction.create,
      index = null,
      _added = null,
      row = null,
      sort = 0;
  const BangumiIndexEdit.update(
    BangumiIndex target,
    this.title,
    this.description,
  ) : action = BangumiIndexAction.update,
      index = target,
      _added = null,
      row = null,
      sort = 0;
  const BangumiIndexEdit.add(
    BangumiIndex target,
    BangumiSubject item, {
    String comment = '',
    this.sort = 0,
  }) : action = BangumiIndexAction.add,
       index = target,
       _added = item,
       row = null,
       title = '',
       description = comment;
  const BangumiIndexEdit.editItem(
    BangumiIndex target,
    BangumiIndexRow original, {
    required String comment,
    required this.sort,
  }) : action = BangumiIndexAction.editItem,
       index = target,
       _added = null,
       row = original,
       title = '',
       description = comment;
  const BangumiIndexEdit.removeItem(
    BangumiIndex target,
    BangumiIndexRow original,
  ) : action = BangumiIndexAction.removeItem,
      index = target,
      _added = null,
      row = original,
      sort = 0,
      title = '',
      description = '';
  const BangumiIndexEdit.collect(BangumiIndex target, {required bool save})
    : action = save ? BangumiIndexAction.save : BangumiIndexAction.remove,
      index = target,
      _added = null,
      row = null,
      title = '',
      description = '',
      sort = 0;

  final BangumiIndexAction action;
  final BangumiIndex? index;
  final BangumiSubject? _added;
  final BangumiIndexRow? row;
  BangumiSubject? get subject => row?.item.subject ?? _added;
  final String title, description;
  final int sort;

  // Never put the title or user text in an operation marker.
  String get key => switch (action) {
    BangumiIndexAction.create => 'create',
    BangumiIndexAction.update => 'update_${index!.id}',
    // Use the same marker for any change to one subject. Never let a
    // different action override an unconfirmed addition, edit or removal.
    BangumiIndexAction.add ||
    BangumiIndexAction.editItem ||
    BangumiIndexAction.removeItem => 'add_${index!.id}_${subject!.id}',
    _ => 'collect_${index!.id}',
  };
}

/// Public wiki history is separate from a viewer's private activity.
enum BangumiWiki { subject, episode, character, person }

class BangumiRevision {
  const BangumiRevision({
    required this.kind,
    required this.targetId,
    required this.id,
    required this.createdAt,
    required this.creator,
    required this.summary,
  });

  final BangumiWiki kind;
  final int targetId, id, createdAt;
  final BangumiUser creator;
  final String summary;

  factory BangumiRevision.fromJson(
    BangumiWiki kind,
    int targetId,
    BangumiJson json,
  ) => BangumiRevision(
    kind: kind,
    targetId: targetId,
    id: _i(json['id']),
    createdAt: _timestamp(json['created_at']),
    creator: BangumiUser.fromJson(_map(json['creator'])),
    summary: _s(json['summary']),
  );
}

/// Only fields from the selected public version. Keep wiki markup inert.
class BangumiSnapshot {
  const BangumiSnapshot({
    this.name = '',
    this.nameCn = '',
    this.body = '',
    this.info = '',
    this.airdate = '',
    this.duration = '',
    this.episodes = 0,
  });

  final String name, nameCn, body, info, airdate, duration;
  final int episodes;

  factory BangumiSnapshot.fromJson(BangumiJson json) => BangumiSnapshot(
    name: _s(json['name'] ?? json['prsn_name']),
    nameCn: _s(json['name_cn']),
    body: _s(
      json['field_summary'] ??
          json['prsn_summary'] ??
          json['summary'] ??
          json['desc'],
    ),
    info: _s(json['field_infobox'] ?? json['prsn_infobox'] ?? json['infobox']),
    airdate: _s(json['airdate']),
    duration: _s(json['duration']),
    episodes: _i(json['field_eps']),
  );
}
