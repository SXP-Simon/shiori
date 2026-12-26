part of 'anilist_client.dart';

const _activityShared =
    '''
  id replyCount likeCount isLiked isSubscribed isLocked siteUrl createdAt user { $_userFields }
''';
const _activityFields =
    '''
  __typename
  ... on ListActivity { $_activityShared status progress media { $_cardFields } }
  ... on TextActivity { $_activityShared text(asHtml:true,htmlVersion:2) }
''';
const _topicFields =
    '$_activityShared title viewCount categories { id name } mediaCategories { $_cardFields }';
const _replyFields =
    '''
  id likeCount isLiked createdAt user { $_userFields }
''';
const _reviewFields =
    '''
  id summary score rating ratingAmount userRating createdAt private
  user { $_userFields } media { $_cardFields isReviewBlocked }
''';

mixin _CommunityQueries on _AniListTransport {
  Future<AniListPage<AniListNotification>> fetchNotifications({
    required String token,
    int page = 1,
    List<String>? types,
  }) async {
    if (token.trim().isEmpty) {
      throw LocalizedStateError(
        '请先授权 AniList',
        'Connect your AniList account first',
      );
    }
    const who = 'id type createdAt user { $_userFields }';
    const discussion = '$who thread { id title }';
    const media = 'id type createdAt media { $_cardFields }';
    const query =
        '''
      query (\$page:Int!, \$types:[NotificationType]) {
        Page(page:\$page,perPage:24) {
          pageInfo {hasNextPage}
          notifications(type_in:\$types,resetNotificationCount:false) {
            __typename
            ... on AiringNotification { $media episode }
            ... on FollowingNotification { $who }
            ... on FollowRequestNotification { $who note }
            ... on FollowRequestAcceptedNotification { $who }
            ... on ActivityMessageNotification { $who activityId }
            ... on ActivityMentionNotification { $who activityId }
            ... on ActivityReplyNotification { $who activityId }
            ... on ActivityReplySubscribedNotification { $who activityId }
            ... on ActivityLikeNotification { $who activityId }
            ... on ActivityReplyLikeNotification { $who activityId }
            ... on ThreadCommentMentionNotification { $discussion commentId }
            ... on ThreadCommentReplyNotification { $discussion commentId }
            ... on ThreadCommentSubscribedNotification { $discussion commentId }
            ... on ThreadCommentLikeNotification { $discussion commentId }
            ... on ThreadLikeNotification { $discussion }
            ... on RelatedMediaAdditionNotification { $media }
            ... on MediaDataChangeNotification { $media reason }
            ... on MediaMergeNotification { $media reason }
            ... on MediaDeletionNotification { id type createdAt deletedMediaTitle reason }
            ... on MediaSubmissionUpdateNotification { $media status notes submittedTitle }
            ... on StaffSubmissionUpdateNotification { id type createdAt status notes staff { $_personFields } }
            ... on CharacterSubmissionUpdateNotification { id type createdAt status notes character { $_personFields } }
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'page': page, 'types': ?types},
    );
    return AniListPage.parse(
      data['Page'],
      'notifications',
      AniListNotification.fromGraphQl,
      where: (row) =>
          row['id'] != null &&
          (row['media'] is! Map || _publicMedia(_node(row['media']))),
    );
  }

  Future<void> markNotificationsRead(String token) async {
    if (token.trim().isEmpty) {
      throw LocalizedStateError(
        '请先授权 AniList',
        'Connect your AniList account first',
      );
    }
    final result = await _query(
      'query { Page(page:1,perPage:1) { notifications(resetNotificationCount:true) { __typename } } }',
      token: token,
      readOnly: false,
    );
    if (_node(result['Page'])['notifications'] is! List) {
      throw LocalizedStateError('未能更新未读数', 'Could not update the unread count');
    }
  }

  Future<AniListUserProfile> fetchUserProfile({
    int? id,
    String? name,
    String? token,
  }) async {
    const query =
        '''
      query (\$id:Int,\$name:String) {
        User(id:\$id, name:\$name) {
          $_userFields bannerImage siteUrl about(asHtml:true,htmlVersion:2)
          isFollowing isFollower isFollowRequested isLocked
          statistics {
            anime { count episodesWatched minutesWatched meanScore genres(limit:8,sort:COUNT_DESC) { genre count } }
            manga { count chaptersRead meanScore genres(limit:8,sort:COUNT_DESC) { genre count } }
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': ?id, 'name': ?name?.trim()},
    );
    return AniListUserProfile.fromGraphQl(
      _node(data['User'], ('未找到该用户', 'User not found')),
    );
  }

  Future<({bool following, bool requested})> toggleFollow({
    required int userId,
    required String token,
  }) async {
    final data = await _query(
      r'mutation ($id:Int!) { ToggleFollow(userId:$id) { isFollowing isFollowRequested } }',
      variables: {'id': userId},
      token: token,
    );
    final user = _node(data['ToggleFollow'], (
      '更新关注失败',
      'Could not update your follows',
    ));
    return (
      following: user['isFollowing'] == true,
      requested: user['isFollowRequested'] == true,
    );
  }

  Future<AniListPage<AniListRef>> fetchConnections({
    required int userId,
    bool followers = false,
    int page = 1,
    String? token,
  }) async {
    final query =
        '''
      query (\$id:Int!, \$page:Int!) {
        Page(page:\$page,perPage:24) {
          pageInfo {hasNextPage}
          users: ${followers ? 'followers' : 'following'}(userId:\$id, sort:ID_DESC) { $_userFields }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'page': page, 'id': userId},
    );
    return AniListPage.parse(
      data['Page'],
      'users',
      (row) => AniListRef.fromGraphQl(AniListKind.user, row),
    );
  }

  Future<AniListPage<AniListActivityItem>> fetchActivities({
    int? userId,
    int? mediaId,
    bool following = false,
    bool textOnly = false,
    int page = 1,
    String? token,
  }) async {
    const query =
        '''
      query (\$user:Int,\$media:Int,\$following:Boolean,\$page:Int!,\$types:[ActivityType]) {
        Page(page:\$page,perPage:20) {
          pageInfo {hasNextPage}
          activities(userId:\$user,mediaId:\$media,isFollowing:\$following,type_in:\$types,sort:ID_DESC) {
            $_activityFields
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'user': ?userId,
        'media': ?mediaId,
        'page': page,
        if (following) 'following': true,
        'types': textOnly
            ? ['TEXT']
            : ['ANIME_LIST', 'MANGA_LIST', if (mediaId == null) 'TEXT'],
      },
    );
    return AniListPage.parse(
      data['Page'],
      'activities',
      AniListActivityItem.fromGraphQl,
      where: (a) =>
          a['id'] != null &&
          (a['media'] is! Map || _publicMedia(_node(a['media']))),
    );
  }

  Future<AniListPage<AniListActivityItem>> fetchThreads({
    int? mediaId,
    int page = 1,
    String? token,
    String? search,
    int? categoryId,
    String sort = 'REPLIED_AT_DESC',
    bool subscribed = false,
  }) async {
    const query =
        '''
      query (\$id:Int, \$page:Int!,\$search:String,\$category:Int,\$sort:[ThreadSort],\$subscribed:Boolean) {
        Page(page:\$page,perPage:20) {
          pageInfo {hasNextPage}
          threads(mediaCategoryId:\$id,sort:\$sort,search:\$search,categoryId:\$category,subscribed:\$subscribed) { $_topicFields body(asHtml:true,htmlVersion:2) }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': ?mediaId,
        'page': page,
        'category': ?categoryId,
        if (search?.trim().isNotEmpty == true) 'search': search!.trim(),
        'sort': [sort],
        if (subscribed) 'subscribed': true,
      },
    );
    return AniListPage.parse(
      data['Page'],
      'threads',
      (row) => AniListActivityItem.fromGraphQl(row, kind: 'thread'),
    );
  }

  Future<AniListActivityItem> fetchActivity(
    int id, {
    bool thread = false,
    String? token,
  }) async {
    const topicQuery =
        'query (\$id:Int!) { Thread(id:\$id) { $_topicFields body(asHtml:true,htmlVersion:2) } }';
    const query =
        '''
        query (\$id:Int!) {
          Activity(id:\$id) {
            $_activityFields
            ... on MessageActivity { id replyCount likeCount isLiked isSubscribed isLocked isPrivate
              siteUrl createdAt message(asHtml:true,htmlVersion:2) messenger { $_userFields } }
          }
        }
        ''';
    final data = await _query(
      thread ? topicQuery : query,
      token: token,
      variables: {'id': id},
    );
    final result = _node(data[thread ? 'Thread' : 'Activity']);
    if (result['id'] == null) {
      throw LocalizedStateError('暂不支持该动态类型', 'Unsupported activity type');
    }
    return AniListActivityItem.fromGraphQl(
      result,
      kind: thread ? 'thread' : null,
    );
  }

  Future<AniListPage<AniListActivityItem>> fetchReplies(
    int id, {
    bool thread = false,
    bool newest = false,
    int? commentId,
    int page = 1,
    String? token,
  }) async {
    const replies =
        'activityReplies(activityId:\$id) { $_replyFields text(asHtml:true,htmlVersion:2) }';
    const fields =
        '$_replyFields threadId comment(asHtml:true,htmlVersion:2) childComments isLocked siteUrl';
    if (thread && commentId != null) {
      // The singular query returns the top-level branch containing the target.
      // Page.threadComments(id:...) can ignore id when threadId is present.
      const target =
          '''
        query (\$id:Int!,\$comment:Int!) {
          ThreadComment(threadId:\$id,id:\$comment) { $fields }
        }
      ''';
      final result = await _query(
        target,
        token: token,
        variables: {'id': id, 'comment': commentId},
      );
      final rows = result['ThreadComment'];
      bool includes(AniListActivityItem item) =>
          item.id == commentId || item.children.any(includes);
      return AniListPage([
        if (rows is List)
          for (final row in rows.whereType<AniListJson>())
            if (row['threadId'] == id)
              if (AniListActivityItem.fromGraphQl(row, kind: 'comment')
                  case final comment when includes(comment))
                comment,
      ]);
    }
    final comments =
        'threadComments(threadId:\$id,sort:${newest ? 'ID_DESC' : 'ID'}) { $fields }';
    final query =
        '''
      query (\$id:Int!,\$page:Int!) {
        Page(page:\$page,perPage:20) {
          pageInfo {hasNextPage}
          replies: ${thread ? comments : replies}
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': id, 'page': page},
    );
    return AniListPage.parse(
      data['Page'],
      'replies',
      (row) => AniListActivityItem.fromGraphQl(
        row,
        kind: thread ? 'comment' : 'reply',
      ),
    );
  }

  Future<AniListActivityItem> postTextActivity({
    required String token,
    required String text,
  }) async {
    const query =
        'mutation (\$text:String!) { SaveTextActivity(text:\$text) { $_activityShared text(asHtml:true,htmlVersion:2) } }';
    final data = await _query(
      query,
      token: token,
      variables: {'text': text.trim()},
    );
    return AniListActivityItem.fromGraphQl(
      _node(data['SaveTextActivity'], (
        '发布公开动态失败',
        'Could not publish this activity',
      )),
    );
  }

  Future<AniListActivityItem> postReply({
    required int id,
    required String token,
    required String text,
    bool thread = false,
    int? parentId,
  }) async {
    const reply =
        '''
      mutation (\$id:Int!, \$text:String!) {
        result: SaveActivityReply(activityId:\$id,text:\$text) {
          $_replyFields text(asHtml:true,htmlVersion:2)
        }
      }
    ''';
    const comment =
        '''
      mutation (\$id:Int!, \$text:String!, \$parent:Int) {
        result: SaveThreadComment(threadId:\$id,comment:\$text,parentCommentId:\$parent) {
          $_replyFields comment(asHtml:true,htmlVersion:2) isLocked siteUrl
        }
      }
    ''';
    final data = await _query(
      thread ? comment : reply,
      token: token,
      variables: {
        'id': id,
        'text': text.trim(),
        if (thread && parentId != null) 'parent': parentId,
      },
    );
    final saved = _node(data['result'], (
      '回复未能发送',
      'Could not send your reply',
    ));
    if (saved['id'] is! int || (saved['id'] as int) <= 0) {
      throw LocalizedStateError(
        '未能确认回复是否发送',
        'Could not confirm whether your reply was sent',
      );
    }
    return AniListActivityItem.fromGraphQl({
      if (saved['comment'] == null && saved['text'] == null)
        'text': text.trim(),
      ...saved,
    }, kind: thread ? 'comment' : 'reply');
  }

  bool canManageOwnContent({
    required int? userId,
    required AniListActivityItem post,
    AniListActivityItem? root,
  }) {
    if (userId == null ||
        userId <= 0 ||
        post.author?.id != userId ||
        post.id <= 0 ||
        post.isLocked ||
        post.isPrivate ||
        (root != null && (root.id <= 0 || root.isLocked))) {
      return false;
    }
    return switch (post.kind) {
      'text' => root == null,
      'reply' => const {'text', 'list', 'message'}.contains(root?.kind),
      'comment' => root?.isThread == true,
      _ => false,
    };
  }

  /// Fetch the author's Markdown and check the authenticated viewer, parent
  /// and lock state together. ThreadComment returns an entire nested branch.
  Future<String> fetchOwnContent({
    required String token,
    required int userId,
    required AniListActivityItem post,
    AniListActivityItem? root,
  }) async {
    if (token.trim().isEmpty ||
        !canManageOwnContent(userId: userId, post: post, root: root)) {
      throw LocalizedStateError(
        '当前无法管理这条内容',
        'This content cannot be managed right now',
      );
    }
    const text = r'''
      query ($id:Int!) {
        Viewer { id }
        Activity(id:$id,type:TEXT) {
          ... on TextActivity { id user { id } isLocked text(asHtml:false) }
        }
      }
    ''';
    const reply = r'''
      query ($id:Int!, $root:Int!) {
        Viewer { id }
        Activity(id:$root) {
          ... on TextActivity { id isLocked }
          ... on ListActivity { id isLocked }
          ... on MessageActivity { id isLocked isPrivate }
        }
        ActivityReply(id:$id,activityId:$root) {
          id user { id } activityId text(asHtml:false)
        }
      }
    ''';
    const comment = r'''
      query ($id:Int!, $root:Int!) {
        Viewer { id }
        Thread(id:$root) { id isLocked }
        ThreadComment(threadId:$root,id:$id) {
          id user { id } threadId isLocked comment(asHtml:false) childComments
        }
      }
    ''';
    final data = await _query(
      switch (post.kind) {
        'text' => text,
        'reply' => reply,
        'comment' => comment,
        _ => throw LocalizedStateError('暂不支持该内容类型', 'Unsupported content type'),
      },
      token: token,
      variables: {'id': post.id, 'root': ?root?.id},
    );
    if (_node(data['Viewer'])['id'] != userId) {
      throw LocalizedStateError(
        '账号已变更，请重新打开',
        'Your account changed. Reopen this page.',
      );
    }
    if (root != null) {
      final parent = _node(data[root.isThread ? 'Thread' : 'Activity']);
      if (parent['id'] != root.id ||
          parent['isLocked'] == true ||
          (root.kind == 'message' && parent['isPrivate'] != root.isPrivate)) {
        throw LocalizedStateError(
          '原帖已锁定或可见范围已更改，请刷新后重试',
          'The original post is locked or its visibility changed. Refresh and try again.',
        );
      }
    }
    AniListJson? findComment(Object? rows) {
      if (rows is! List) return null;
      for (final row in rows.whereType<AniListJson>()) {
        if (row['threadId'] != root?.id || row['isLocked'] == true) continue;
        if (row['id'] == post.id) return row;
        final child = findComment(row['childComments']);
        if (child != null) return child;
      }
      return null;
    }

    final item = switch (post.kind) {
      'comment' => _node(findComment(data['ThreadComment']), (
        '未找到可编辑的评论',
        'No editable comment found',
      )),
      'reply' => _node(data['ActivityReply']),
      _ => _node(data['Activity']),
    };
    final source = item[post.kind == 'comment' ? 'comment' : 'text'];
    if (item['id'] != post.id ||
        _node(item['user'])['id'] != userId ||
        item['isLocked'] == true ||
        (post.kind == 'reply' && item['activityId'] != root?.id) ||
        source is! String) {
      throw LocalizedStateError(
        '无法确认原文或编辑权限，请刷新后重试',
        'Could not confirm edit access to the original post. Refresh and try again.',
      );
    }
    return source;
  }

  /// Change only the body. Never supply a new parent, lock or visibility.
  /// Return the server-rendered body so the reader can keep the loaded tree.
  Future<String> editOwnContent({
    required String token,
    required int userId,
    required AniListActivityItem post,
    required String text,
    AniListActivityItem? root,
  }) async {
    if (!canManageOwnContent(userId: userId, post: post, root: root)) {
      throw LocalizedStateError(
        '当前无法编辑这条内容',
        'This content cannot be edited right now',
      );
    }
    if (text.trim().isEmpty) {
      throw LocalizedArgumentError('请先输入内容', 'Enter some text first');
    }
    const activity = r'''
      mutation ($id:Int!, $text:String!) {
        result: SaveTextActivity(id:$id,text:$text) {
          id user { id } text(asHtml:true,htmlVersion:2)
        }
      }
    ''';
    const reply = r'''
      mutation ($id:Int!, $root:Int!, $text:String!) {
        result: SaveActivityReply(id:$id,activityId:$root,text:$text) {
          id user { id } activityId text(asHtml:true,htmlVersion:2)
        }
      }
    ''';
    const comment = r'''
      mutation ($id:Int!, $root:Int!, $text:String!) {
        result: SaveThreadComment(id:$id,threadId:$root,comment:$text) {
          id user { id } threadId comment(asHtml:true,htmlVersion:2)
        }
      }
    ''';
    final data = await _query(
      switch (post.kind) {
        'text' => activity,
        'reply' => reply,
        'comment' => comment,
        _ => throw LocalizedStateError('暂不支持该内容类型', 'Unsupported content type'),
      },
      token: token,
      variables: {'id': post.id, 'root': ?root?.id, 'text': text},
    );
    final result = _node(data['result'], (
      '未能确认修改结果，请刷新后检查',
      'Could not confirm your changes. Refresh to check.',
    ));
    final body = result[post.kind == 'comment' ? 'comment' : 'text'];
    if (result['id'] != post.id ||
        _node(result['user'])['id'] != userId ||
        (post.kind == 'reply' && result['activityId'] != root?.id) ||
        (post.kind == 'comment' && result['threadId'] != root?.id) ||
        body is! String ||
        body.trim().isEmpty) {
      throw LocalizedStateError(
        '未能确认修改结果，请刷新后检查',
        'Could not confirm your changes. Refresh to check.',
      );
    }
    return body;
  }

  Future<void> deleteOwnContent({
    required String token,
    required int userId,
    required AniListActivityItem post,
    AniListActivityItem? root,
  }) async {
    if (!canManageOwnContent(userId: userId, post: post, root: root)) {
      throw LocalizedStateError(
        '当前无法删除这条内容',
        'This content cannot be deleted right now',
      );
    }
    final mutation = switch (post.kind) {
      'text' => 'DeleteActivity',
      'reply' => 'DeleteActivityReply',
      'comment' => 'DeleteThreadComment',
      _ => throw LocalizedStateError('暂不支持该内容类型', 'Unsupported content type'),
    };
    final data = await _query(
      'mutation (\$id:Int!) { result: $mutation(id:\$id) { deleted } }',
      token: token,
      variables: {'id': post.id},
    );
    if (_node(data['result'])['deleted'] != true) {
      throw LocalizedStateError(
        '未能确认删除结果，请刷新后检查',
        'Could not confirm deletion. Refresh to check.',
      );
    }
  }

  Future<AniListLike> toggleLike({
    required String token,
    required AniListLikeType type,
    required int id,
  }) async {
    const query = r'''
      mutation ($id:Int!, $type:LikeableType!) {
        ToggleLikeV2(id:$id,type:$type) {
          ... on ListActivity { isLiked likeCount }
          ... on TextActivity { isLiked likeCount }
          ... on MessageActivity { isLiked likeCount }
          ... on ActivityReply { isLiked likeCount }
          ... on Thread { isLiked likeCount }
          ... on ThreadComment { isLiked likeCount }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': id, 'type': type.apiValue},
    );
    final result = _node(data['ToggleLikeV2'], (
      '点赞未生效',
      'Could not update this like',
    ));
    if (result['isLiked'] is! bool || result['likeCount'] is! int) {
      throw LocalizedStateError(
        '无法确认点赞状态',
        'Could not confirm the like status',
      );
    }
    return (
      isLiked: result['isLiked'] as bool,
      likeCount: result['likeCount'] as int,
    );
  }

  Future<AniListPage<AniListRef>> fetchLikes({
    required int id,
    required AniListLikeType type,
    int page = 1,
    String? token,
  }) async {
    const query =
        '''
      query (\$id:Int!,\$type:LikeableType!,\$page:Int!) {
        Page(page:\$page,perPage:24) {
          pageInfo {hasNextPage} likes(likeableId:\$id,type:\$type) { $_userFields }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': id, 'type': type.apiValue, 'page': page},
    );
    return AniListPage.parse(
      data['Page'],
      'likes',
      (row) => AniListRef.fromGraphQl(AniListKind.user, row),
    );
  }

  Future<bool> subscribe({
    required String token,
    required int id,
    required bool subscribe,
    bool thread = false,
  }) async {
    const topic =
        r'mutation ($id:Int!, $value:Boolean!) { result: ToggleThreadSubscription(threadId:$id,subscribe:$value) { isSubscribed } }';
    const activity = r'''
      mutation ($id:Int!, $value:Boolean!) {
        result: ToggleActivitySubscription(activityId:$id,subscribe:$value) {
          ... on ListActivity {isSubscribed} ... on TextActivity {isSubscribed}
          ... on MessageActivity {isSubscribed}
        }
      }
    ''';
    final data = await _query(
      thread ? topic : activity,
      token: token,
      variables: {'id': id, 'value': subscribe},
    );
    return _node(data['result'], (
          '订阅状态更新失败',
          'Could not update your subscription',
        ))['isSubscribed'] ==
        true;
  }

  Future<AniListPage<AniListReview>> fetchReviews({
    int? mediaId,
    int? userId,
    int page = 1,
    bool newest = false,
    String? token,
  }) async {
    const query =
        '''
      query (\$id:Int,\$user:Int,\$page:Int!,\$sort:[ReviewSort]) {
        Page(page:\$page,perPage:16) {
          pageInfo {hasNextPage}
          reviews(mediaId:\$id,userId:\$user,sort:\$sort) { $_reviewFields }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': ?mediaId,
        'user': ?userId,
        'page': page,
        'sort': [newest ? 'ID_DESC' : 'RATING_DESC'],
      },
    );
    return AniListPage.parse(
      data['Page'],
      'reviews',
      AniListReview.fromGraphQl,
      where: (row) => row['media'] is! Map || _publicMedia(_node(row['media'])),
    );
  }

  Future<AniListReview> fetchReview(int id, {String? token}) async {
    const query =
        'query (\$id:Int!) { Review(id:\$id) { $_reviewFields body(asHtml:true,htmlVersion:2) } }';
    final data = await _query(query, token: token, variables: {'id': id});
    return AniListReview.fromGraphQl(_node(data['Review']));
  }

  Future<AniListReview?> findMyReview({
    required int mediaId,
    required int userId,
    required String token,
  }) async {
    if (token.trim().isEmpty) {
      throw LocalizedStateError(
        '请先授权 AniList',
        'Connect your AniList account first',
      );
    }
    // Fetch the author's Markdown for editing, never the rendered HTML.
    const query =
        '''
      query (\$media:Int!,\$user:Int!) {
        Page(page:1,perPage:1) {
          reviews(mediaId:\$media,userId:\$user) { $_reviewFields rawBody:body(asHtml:false) }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'media': mediaId, 'user': userId},
    );
    final entries = _node(data['Page'])['reviews'];
    if (entries is! List) {
      throw LocalizedStateError('未能读取已有长评', 'Could not load your review');
    }
    if (entries.isEmpty) return null;
    final review = AniListReview.fromGraphQl(_node(entries.first));
    if (review.author?.id != userId ||
        review.media?.id != mediaId ||
        review.id <= 0) {
      throw LocalizedStateError(
        '账号或作品已变更，请重试',
        'The account or title changed. Try again.',
      );
    }
    return review;
  }

  Future<AniListReview> saveReview({
    required String token,
    required int mediaId,
    required String summary,
    required String body,
    required int score,
    required bool isPrivate,
    int? id,
  }) async {
    if (summary.trim().isEmpty ||
        body.trim().isEmpty ||
        score < 0 ||
        score > 100) {
      throw LocalizedArgumentError(
        '请填写长评摘要、正文和 0 到 100 的评分',
        'Enter a summary, review and score from 0 to 100.',
      );
    }
    const query =
        '''
      mutation (\$id:Int,\$media:Int!,\$summary:String!,\$body:String!,\$score:Int!,\$private:Boolean!) {
        SaveReview(id:\$id,mediaId:\$media,summary:\$summary,body:\$body,score:\$score,private:\$private) {
          $_reviewFields body(asHtml:true,htmlVersion:2)
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': ?id,
        'media': mediaId,
        'summary': summary.trim(),
        'body': body,
        'score': score,
        'private': isPrivate,
      },
    );
    return AniListReview.fromGraphQl(
      _node(data['SaveReview'], ('长评保存失败', 'Could not save your review')),
    );
  }

  Future<int> createThread({
    required String token,
    required String title,
    required String body,
    required int categoryId,
    int? mediaId,
  }) async {
    if (title.trim().isEmpty || body.trim().isEmpty || categoryId <= 0) {
      throw LocalizedArgumentError(
        '请选择分类并填写标题和内容',
        'Choose a category and enter a title and message',
      );
    }
    const query = r'''
      mutation ($title:String!,$body:String!,$categories:[Int],$media:[Int]) {
        SaveThread(title:$title,body:$body,categories:$categories,mediaCategories:$media) { id }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'title': title.trim(),
        'body': body,
        'categories': [categoryId],
        if (mediaId != null) 'media': [mediaId],
      },
    );
    final id = _node(data['SaveThread'], (
      '发布讨论失败',
      'Could not create the thread',
    ))['id'];
    if (id is! int || id <= 0) {
      throw LocalizedStateError('未能获取讨论详情', 'Could not load the thread');
    }
    return id;
  }

  Future<AniListReview> rateReview({
    required String token,
    required int id,
    required String rating,
  }) async {
    const query =
        '''
      mutation (\$id:Int!,\$rating:ReviewRating!) {
        RateReview(reviewId:\$id,rating:\$rating) { $_reviewFields body(asHtml:true,htmlVersion:2) }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': id, 'rating': rating},
    );
    return AniListReview.fromGraphQl(
      _node(data['RateReview'], ('评价失败', 'Could not submit your rating')),
    );
  }
}
