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
    this.englishSummary,
    this.subject = '',
    this.media,
    this.author,
    this.recipient,
    this.isPinned = false,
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
  final String? englishSummary;
  String summaryFor({required bool chinese}) =>
      chinese ? summary : englishSummary ?? summary;
  final String subject;
  final AniListRef? media;
  final AniListRef? author;
  final AniListRef? recipient;
  final bool isPinned;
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
  bool canPin(int? viewerId) =>
      viewerId != null &&
      viewerId > 0 &&
      id > 0 &&
      author?.id == viewerId &&
      (kind == 'list' || kind == 'text') &&
      !isPrivate &&
      !isLocked;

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
    final user = _object(type == 'message' ? data['messenger'] : data['user']);
    final recipient = _object(data['recipient']);
    final id = _asInt(data['id']);
    final status = _string(data['status']);
    final progress = _string(data['progress']);
    final original = '$status $progress'.trim();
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
      'reread chapter' => '重读了第 $progress 话',
      'reread' => '已重读',
      _ => '$status $progress'.trim(),
    };
    return AniListActivityItem(
      id: id,
      kind: type,
      subject: _string(data['title']),
      englishSummary: type == 'list' && original.isNotEmpty
          ? original[0].toUpperCase() + original.substring(1)
          : null,
      summary: switch (type) {
        'list' => listSummary,
        'message' => _string(data['message']),
        _ => _string(data['text'] ?? data['body'] ?? data['comment']),
      },
      author: _asInt(user['id']) > 0
          ? AniListRef.fromGraphQl(AniListKind.user, user)
          : null,
      recipient: type == 'message' && _asInt(recipient['id']) > 0
          ? AniListRef.fromGraphQl(AniListKind.user, recipient)
          : null,
      isPinned: data['isPinned'] == true,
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
    this.englishText,
    required this.createdAt,
    this.entity,
    this.activityId,
    this.threadId,
    this.commentId,
    this.detail = '',
  });

  final int id;
  final String text;
  final String? englishText;
  String textFor({required bool chinese}) =>
      chinese ? text : englishText ?? text;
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
    String notification(bool chinese) {
      String label(String zh, String en) => chinese ? zh : en;
      final status = switch (_string(row['status']).toUpperCase()) {
        'ACCEPTED' => label('已通过', 'accepted'),
        'PARTIALLY_ACCEPTED' => label('部分通过', 'partially accepted'),
        'REJECTED' => label('未通过', 'rejected'),
        'PENDING' => label('审核中', 'pending'),
        _ => label('状态已更新', 'updated'),
      };
      final action = switch (type) {
        'AIRING' => label(
          '第 ${row['episode']} 集已播出',
          'Episode ${row['episode']} has aired',
        ),
        'ACTIVITY_MESSAGE' => label('给你留言', 'sent you a message'),
        'ACTIVITY_MENTION' => label('在动态中提到了你', 'mentioned you in an activity'),
        'ACTIVITY_REPLY' => label('回复了你的动态', 'replied to your activity'),
        'ACTIVITY_REPLY_SUBSCRIBED' => label(
          '回复了你订阅的动态',
          'replied to an activity you follow',
        ),
        'ACTIVITY_LIKE' => label('赞了你的动态', 'liked your activity'),
        'ACTIVITY_REPLY_LIKE' => label('赞了你的回复', 'liked your reply'),
        'THREAD_COMMENT_MENTION' => label(
          '在讨论中提到了你',
          'mentioned you in a thread',
        ),
        'THREAD_COMMENT_REPLY' => label('回复了你的评论', 'replied to your comment'),
        'THREAD_SUBSCRIBED' => label(
          '在你订阅的讨论中发言',
          'posted in a thread you follow',
        ),
        'THREAD_LIKE' => label('赞了你的讨论', 'liked your thread'),
        'THREAD_COMMENT_LIKE' => label('赞了你的评论', 'liked your comment'),
        'FOLLOWING' => label('关注了你', 'followed you'),
        'FOLLOW_REQUEST' => label('请求关注你', 'requested to follow you'),
        'FOLLOW_REQUEST_ACCEPTED' => label(
          '接受了你的关注请求',
          'accepted your follow request',
        ),
        'RELATED_MEDIA_ADDITION' => label('新增关联作品', 'New related title'),
        'MEDIA_DATA_CHANGE' => label('作品资料有更新', 'Title information updated'),
        'MEDIA_MERGE' => label('作品已合并', 'Title merged'),
        'MEDIA_DELETION' => label('作品已删除', 'Title removed'),
        'MEDIA_SUBMISSION_UPDATE' => label(
          '作品资料提交$status',
          'Title submission $status',
        ),
        'STAFF_SUBMISSION_UPDATE' => label(
          '人员资料提交$status',
          'Staff submission $status',
        ),
        'CHARACTER_SUBMISSION_UPDATE' => label(
          '角色资料提交$status',
          'Character submission $status',
        ),
        _ => label('AniList 通知', 'AniList notification'),
      };
      return [name, action].where((s) => s.isNotEmpty).join(' · ');
    }

    final activityId = _asInt(row['activityId']);
    final threadId = _asInt(thread['id'] ?? row['threadId']);
    final commentId = _asInt(row['commentId']);
    return AniListNotification(
      id: _asInt(row['id']),
      text: notification(true),
      englishText: notification(false),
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
    this.updatedAt = 0,
    this.visibilityKnown = false,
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
  final int updatedAt;
  // Review.private is nullable. The server can return readable text without
  // confirming whether sharing or changing its visibility is appropriate.
  final bool visibilityKnown;
  final bool isPrivate;
  bool get isPublic => visibilityKnown && !isPrivate;
  final String rawBody;
  final bool reviewBlocked;
  final AniListRef? media;
  final AniListRef? author;

  bool canDelete(int? viewerId) =>
      visibilityKnown &&
      viewerId != null &&
      viewerId > 0 &&
      author?.id == viewerId &&
      id > 0 &&
      updatedAt > 0 &&
      media != null &&
      media!.kind.isMedia &&
      media!.id > 0 &&
      body.isNotEmpty;

  factory AniListReview.fromGraphQl(AniListJson data) {
    final media = _object(data['media']);
    return AniListReview(
      id: _asInt(data['id']),
      summary: _string(data['summary']),
      rawBody: data['rawBody']?.toString() ?? '',
      visibilityKnown: data['private'] is bool,
      isPrivate: data['private'] == true,
      reviewBlocked: media['isReviewBlocked'] == true,
      body: _string(data['body']),
      score: _asInt(data['score']),
      rating: _asInt(data['rating']),
      ratingAmount: _asInt(data['ratingAmount']),
      userRating: _string(data['userRating'] ?? 'NO_VOTE'),
      createdAt: _asInt(data['createdAt']),
      updatedAt: _asInt(data['updatedAt']),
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
    this.isBlocked = false,
    this.createdAt = 0,
    this.profileColor = '',
    this.badge = '',
    required this.mangaCount,
    required this.chapters,
    this.volumes = 0,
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
  final bool isBlocked;
  final int createdAt;
  final String profileColor;
  final String badge;
  final int mangaCount;
  final int chapters;
  final int volumes;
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
      isBlocked: data['isBlocked'] == true,
      createdAt: _asInt(data['createdAt']),
      profileColor: _string(_object(data['options'])['profileColor']),
      badge: _asInt(data['donatorTier']) > 0
          ? _string(data['donatorBadge'])
          : '',
      mangaCount: _asInt(manga['count']),
      chapters: _asInt(manga['chaptersRead']),
      volumes: _asInt(manga['volumesRead']),
      mangaScore: _asDouble(manga['meanScore']),
      animeGenres: genres('anime'),
      mangaGenres: genres('manga'),
    );
  }
}
