part of 'anilist_models.dart';

enum AniListLikeType {
  activity('ACTIVITY'),
  reply('ACTIVITY_REPLY'),
  thread('THREAD'),
  comment('THREAD_COMMENT');

  const AniListLikeType(this.apiValue);
  final String apiValue;
}

typedef AniListLike = ({bool isLiked, int likeCount});
typedef AniListLikeKey = (AniListLikeType, int);

/// Both text and list activities have the same thread controls. A forum topic
/// uses a different mutation and URL, but has the same author and reactions.
class AniListActivityItem {
  const AniListActivityItem({
    required this.id,
    required this.kind,
    required this.summary,
    this.subject = '',
    this.media,
    this.author,
    this.likeCount = 0,
    this.replyCount = 0,
    this.isLiked = false,
    this.isSubscribed = false,
    this.isLocked = false,
    this.isPrivate = false,
    this.siteUrl = '',
    this.createdAt = 0,
    this.children = const [],
    this.categories = const {},
    this.mediaCategories = const [],
    this.viewCount = 0,
  });

  final int id;
  final String kind;
  final String summary;
  final String subject;
  final AniListRef? media;
  final AniListRef? author;
  final int likeCount;
  final int replyCount;
  final bool isLiked;
  final bool isSubscribed;
  final bool isLocked;
  final bool isPrivate;
  final String siteUrl;
  final int createdAt;
  final List<AniListActivityItem> children;
  final Map<int, String> categories;
  final List<AniListRef> mediaCategories;
  final int viewCount;

  bool get isThread => kind == 'thread';
  AniListLikeType get likeType => switch (kind) {
    'thread' => AniListLikeType.thread,
    'comment' => AniListLikeType.comment,
    'reply' => AniListLikeType.reply,
    _ => AniListLikeType.activity,
  };

  factory AniListActivityItem.fromGraphQl(
    AniListJson data, {
    String? kind,
    int depth = 0,
  }) {
    final type =
        kind ??
        switch (data['__typename']) {
          'ListActivity' => 'list',
          'MessageActivity' => 'message',
          'Thread' => 'thread',
          'ActivityReply' => 'reply',
          'ThreadComment' => 'comment',
          _ => 'text',
        };
    final media = _object(data['media']);
    final user = _object(data['user'] ?? data['messenger']);
    final id = _asInt(data['id']);
    final status = _string(data['status']);
    final progress = _string(data['progress']);
    final listSummary = switch (status.toLowerCase()) {
      'plans to watch' => '计划观看',
      'watched episode' => '看了第 $progress 集',
      'completed' => '已完成',
      'paused watching' => '暂停观看',
      'dropped' => '已放弃',
      'rewatched episode' => '重看了第 $progress 集',
      'rewatched' => '已重温',
      'plans to read' => '计划阅读',
      'read chapter' => '读了第 $progress 话',
      'paused reading' => '暂停阅读',
      _ => '$status $progress'.trim(),
    };
    return AniListActivityItem(
      id: id,
      kind: type,
      subject: _string(data['title']),
      summary: type == 'list'
          ? listSummary
          : _string(
              data['text'] ??
                  data['body'] ??
                  data['comment'] ??
                  data['message'],
            ),
      author: _asInt(user['id']) > 0
          ? AniListRef.fromGraphQl(AniListKind.user, user)
          : null,
      media: _asInt(media['id']) > 0 && media['isAdult'] != true
          ? AniListRef.fromGraphQl(AniListKind.media(media['type']), media)
          : null,
      likeCount: _asInt(data['likeCount']),
      replyCount: _asInt(data['replyCount']),
      isLiked: data['isLiked'] == true,
      isLocked: data['isLocked'] == true,
      isPrivate: type == 'message' && data['isPrivate'] != false,
      isSubscribed: data['isSubscribed'] == true,
      createdAt: _asInt(data['createdAt']),
      siteUrl: _string(
        data['siteUrl'] ??
            'https://anilist.co/${type == 'thread' ? 'forum/thread' : 'activity'}/$id',
      ),
      categories: {
        for (final category in _objects(data['categories']))
          if (_asInt(category['id']) > 0)
            _asInt(category['id']): _string(category['name']),
      },
      mediaCategories: [
        for (final media in _objects(data['mediaCategories']))
          if (_asInt(media['id']) > 0 && media['isAdult'] != true)
            AniListRef.fromGraphQl(AniListKind.media(media['type']), media),
      ],
      viewCount: _asInt(data['viewCount']),
      children: [
        if (depth < 8)
          for (final child in _objects(data['childComments']))
            if (_asInt(child['id']) > 0)
              AniListActivityItem.fromGraphQl(
                child,
                kind: 'comment',
                depth: depth + 1,
              ),
      ],
    );
  }
}

class AniListNotification {
  const AniListNotification({
    required this.id,
    required this.text,
    required this.createdAt,
    this.entity,
    this.activityId,
    this.threadId,
    this.commentId,
    this.detail = '',
  });

  final int id;
  final String text;
  final String detail;
  final int createdAt;
  final AniListRef? entity;
  final int? activityId;
  final int? threadId;
  final int? commentId;

  String? get destination {
    if (threadId != null) {
      final path = '/forum/thread/$threadId';
      return commentId == null ? path : '$path/comment/$commentId';
    }
    if (activityId != null) return '/activity/$activityId';
    return entity?.siteUrl;
  }

  factory AniListNotification.fromGraphQl(AniListJson row) {
    final type = _string(row['type']);
    final media = _object(row['media']);
    final thread = _object(row['thread']);
    final user = _object(row['user']);
    final character = _object(row['character']);
    final staff = _object(row['staff']);
    final entity = _asInt(user['id']) > 0
        ? AniListRef.fromGraphQl(AniListKind.user, user)
        : _asInt(media['id']) > 0 && media['isAdult'] != true
        ? AniListRef.fromGraphQl(AniListKind.media(media['type']), media)
        : _asInt(character['id']) > 0
        ? AniListRef.fromGraphQl(AniListKind.character, character)
        : _asInt(staff['id']) > 0
        ? AniListRef.fromGraphQl(AniListKind.staff, staff)
        : null;
    final name =
        entity?.name ??
        _string(row['deletedMediaTitle'] ?? row['submittedTitle']);
    final status = switch (_string(row['status']).toUpperCase()) {
      'ACCEPTED' => '已通过',
      'PARTIALLY_ACCEPTED' => '部分通过',
      'REJECTED' => '未通过',
      'PENDING' => '审核中',
      _ => '状态已更新',
    };
    final action = switch (type) {
      'AIRING' => '第 ${row['episode']} 集已播出',
      'ACTIVITY_MESSAGE' => '给你留言',
      'ACTIVITY_MENTION' => '在动态中提到了你',
      'ACTIVITY_REPLY' => '回复了你的动态',
      'ACTIVITY_REPLY_SUBSCRIBED' => '回复了你订阅的动态',
      'ACTIVITY_LIKE' => '赞了你的动态',
      'ACTIVITY_REPLY_LIKE' => '赞了你的回复',
      'THREAD_COMMENT_MENTION' => '在讨论中提到了你',
      'THREAD_COMMENT_REPLY' => '回复了你的评论',
      'THREAD_SUBSCRIBED' => '在你订阅的讨论中发言',
      'THREAD_LIKE' => '赞了你的讨论',
      'THREAD_COMMENT_LIKE' => '赞了你的评论',
      'FOLLOWING' => '关注了你',
      'FOLLOW_REQUEST' => '请求关注你',
      'FOLLOW_REQUEST_ACCEPTED' => '接受了你的关注请求',
      'RELATED_MEDIA_ADDITION' => '新增关联作品',
      'MEDIA_DATA_CHANGE' => '作品资料有更新',
      'MEDIA_MERGE' => '作品已合并',
      'MEDIA_DELETION' => '作品已删除',
      'MEDIA_SUBMISSION_UPDATE' => '作品资料提交$status',
      'STAFF_SUBMISSION_UPDATE' => '人员资料提交$status',
      'CHARACTER_SUBMISSION_UPDATE' => '角色资料提交$status',
      _ => 'AniList 通知',
    };
    final activityId = _asInt(row['activityId']);
    final threadId = _asInt(thread['id'] ?? row['threadId']);
    final commentId = _asInt(row['commentId']);
    return AniListNotification(
      id: _asInt(row['id']),
      text: [name, action].where((s) => s.isNotEmpty).join(' · '),
      detail: _string(
        thread['title'] ?? row['reason'] ?? row['note'] ?? row['notes'],
      ),
      createdAt: _asInt(row['createdAt']),
      entity: entity,
      threadId: threadId > 0 ? threadId : null,
      commentId: commentId > 0 ? commentId : null,
      activityId: activityId > 0 ? activityId : null,
    );
  }
}

class AniListReview {
  const AniListReview({
    required this.id,
    required this.summary,
    required this.body,
    required this.score,
    required this.rating,
    required this.ratingAmount,
    required this.userRating,
    required this.createdAt,
    this.isPrivate = false,
    this.rawBody = '',
    this.reviewBlocked = false,
    this.media,
    this.author,
  });

  final int id;
  final String summary;
  final String body;
  final int score;
  final int rating;
  final int ratingAmount;
  final String userRating;
  final int createdAt;
  final bool isPrivate;
  final String rawBody;
  final bool reviewBlocked;
  final AniListRef? media;
  final AniListRef? author;

  factory AniListReview.fromGraphQl(AniListJson data) {
    final media = _object(data['media']);
    return AniListReview(
      id: _asInt(data['id']),
      summary: _string(data['summary']),
      rawBody: data['rawBody']?.toString() ?? '',
      isPrivate: data['private'] == true,
      reviewBlocked: media['isReviewBlocked'] == true,
      body: _string(data['body']),
      score: _asInt(data['score']),
      rating: _asInt(data['rating']),
      ratingAmount: _asInt(data['ratingAmount']),
      userRating: _string(data['userRating'] ?? 'NO_VOTE'),
      createdAt: _asInt(data['createdAt']),
      media: media.isNotEmpty && media['isAdult'] != true
          ? AniListRef.fromGraphQl(AniListKind.media(media['type']), media)
          : null,
      author: data['user'] is Map
          ? AniListRef.fromGraphQl(AniListKind.user, _object(data['user']))
          : null,
    );
  }
}

class AniListUserProfile {
  const AniListUserProfile({
    required this.user,
    required this.about,
    required this.isFollowing,
    required this.isFollower,
    required this.requested,
    required this.isLocked,
    required this.mangaCount,
    required this.chapters,
    required this.mangaScore,
    required this.animeGenres,
    required this.mangaGenres,
  });

  final AniListUser user;
  final String about;
  final bool isFollowing;
  final bool isFollower;
  final bool requested;
  final bool isLocked;
  final int mangaCount;
  final int chapters;
  final double mangaScore;
  final Map<String, int> animeGenres;
  final Map<String, int> mangaGenres;

  factory AniListUserProfile.fromGraphQl(AniListJson data) {
    final stats = _object(data['statistics']);
    final manga = _object(stats['manga']);
    Map<String, int> genres(String key) => {
      for (final row in _objects(_object(stats[key])['genres']))
        _string(row['genre']): _asInt(row['count']),
    };
    return AniListUserProfile(
      user: AniListUser.fromGraphQl(data),
      about: _string(data['about']),
      isFollowing: data['isFollowing'] == true,
      isFollower: data['isFollower'] == true,
      requested: data['isFollowRequested'] == true,
      isLocked: data['isLocked'] == true,
      mangaCount: _asInt(manga['count']),
      chapters: _asInt(manga['chaptersRead']),
      mangaScore: _asDouble(manga['meanScore']),
      animeGenres: genres('anime'),
      mangaGenres: genres('manga'),
    );
  }
}
