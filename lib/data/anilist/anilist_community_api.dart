part of 'anilist_client.dart';

const _activityShared =
    '''
  id replyCount likeCount isLiked isSubscribed isLocked siteUrl createdAt user { $_userFields }
''';
const _activityFields =
    '''
  __typename
  ... on ListActivity { $_activityShared isPinned status progress media { $_cardFields } }
  ... on TextActivity { $_activityShared isPinned text(asHtml:true,htmlVersion:2) }
''';
const _messageFields =
    '''
  ... on MessageActivity {
    id replyCount likeCount isLiked isSubscribed isLocked isPrivate siteUrl createdAt
    recipientId messengerId recipient { $_userFields } messenger { $_userFields }
    message(asHtml:true,htmlVersion:2)
  }
''';
const _topicFields =
    '$_activityShared title viewCount categories { id name } mediaCategories { $_cardFields }';
const _replyFields =
    '''
  id likeCount isLiked createdAt user { $_userFields }
''';
const _reviewFields =
    '''
  id userId mediaId summary score rating ratingAmount userRating createdAt updatedAt private
  user { $_userFields } media { $_cardFields isReviewBlocked }
''';

/// The mutation may have reached AniList. A subsequent send is a new
/// message, unlike retrying the read-only recipient check.
class AniListMessageDeliveryUnconfirmed extends LocalizedStateError {
  AniListMessageDeliveryUnconfirmed()
    : super(
        '未能确认发送结果。请先检查“已发送”，避免重复留言。',
        'Delivery could not be confirmed. Check Sent before trying again.',
      );
}

// The author or media node can be missing, for example after a deletion.
// Never attach a body to a different profile or title.
bool _reviewIdentityMatches(AniListJson row) =>
    (row['user'] == null ||
        (row['user'] is Map && row['userId'] == row['user']['id'])) &&
    (row['media'] == null ||
        (row['media'] is Map && row['mediaId'] == row['media']['id']));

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
          isFollowing isFollower isFollowRequested isLocked isBlocked
          createdAt donatorTier donatorBadge options { profileColor }
          statistics {
            anime { count episodesWatched minutesWatched meanScore genres(limit:8,sort:COUNT_DESC) { genre count } }
            manga { count chaptersRead volumesRead meanScore genres(limit:8,sort:COUNT_DESC) { genre count } }
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': ?id, 'name': ?name?.trim()},
    );
    final user = _node(data['User'], ('未找到该用户', 'User not found'));
    if (id != null && user['id'] != id) {
      throw LocalizedStateError('无法核对用户资料', 'Could not verify this profile.');
    }
    return AniListUserProfile.fromGraphQl(user);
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
    AniListKind? listKind,
    DateTime? day,
    int page = 1,
    String? token,
  }) async {
    if (listKind != null && (textOnly || !listKind.isMedia)) {
      throw LocalizedArgumentError('请选择动画或漫画', 'Select anime or manga');
    }
    final utc = day?.toUtc();
    final start = utc == null
        ? null
        : DateTime.utc(utc.year, utc.month, utc.day).millisecondsSinceEpoch ~/
              1000;
    final sort = userId != null && day == null
        ? '[PINNED, ID_DESC]'
        : 'ID_DESC';
    final query =
        '''
      query (\$user:Int,\$media:Int,\$following:Boolean,\$page:Int!,\$types:[ActivityType],\$after:Int,\$before:Int) {
        Page(page:\$page,perPage:20) {
          pageInfo {hasNextPage}
          activities(userId:\$user,mediaId:\$media,isFollowing:\$following,type_in:\$types,
            createdAt_greater:\$after,createdAt_lesser:\$before,sort:$sort) {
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
        if (start != null) ...{
          'after': start - 1,
          'before': start + Duration.secondsPerDay,
        },
        'types': textOnly
            ? ['TEXT']
            : listKind != null
            ? ['${listKind.type}_LIST']
            : ['ANIME_LIST', 'MANGA_LIST', if (mediaId == null) 'TEXT'],
      },
    );
    return AniListPage.parse(
      data['Page'],
      'activities',
      AniListActivityItem.fromGraphQl,
      where: (a) =>
          a['id'] != null &&
          (a['__typename'] == 'TextActivity' ||
              a['__typename'] == 'ListActivity') &&
          (a['media'] is! Map || _publicMedia(_node(a['media']))),
    );
  }

  /// An owner's inbox/outbox is requested explicitly and checked against
  /// Viewer. Another user's profile never includes the reader's private mail.
  Future<AniListPage<AniListActivityItem>> fetchMessages({
    required int userId,
    int? viewerId,
    bool sent = false,
    int page = 1,
    String? token,
  }) async {
    final own =
        userId == viewerId && userId > 0 && token?.trim().isNotEmpty == true;
    if (userId <= 0 || (sent && !own)) {
      throw LocalizedStateError(
        '仅能查看自己的发件箱',
        'Only your own sent messages are available.',
      );
    }
    final field = sent ? 'messengerId' : 'userId';
    final query =
        '''
      query (\$id:Int!,\$page:Int!) {
        ${own ? 'Viewer { id }' : ''}
        Page(page:\$page,perPage:20) {
          pageInfo { hasNextPage }
          activities($field:\$id,type:MESSAGE,sort:ID_DESC) {
            __typename
            $_messageFields
          }
        }
      }
    ''';
    final data = await _query(
      query,
      variables: {'id': userId, 'page': page},
      token: token,
    );
    if (own && _node(data['Viewer'])['id'] != viewerId) {
      throw LocalizedStateError(
        '账号已变更，请重新打开',
        'Your account changed. Reopen this page.',
      );
    }
    return AniListPage.parse(
      _node(data['Page']),
      'activities',
      AniListActivityItem.fromGraphQl,
      where: (row) {
        final from = row['messenger'];
        final to = row['recipient'];
        return row['__typename'] == 'MessageActivity' &&
            row['id'] is int &&
            (row['id'] as int) > 0 &&
            (row['isPrivate'] == false || (own && row['isPrivate'] == true)) &&
            row[sent ? 'messengerId' : 'recipientId'] == userId &&
            row['messengerId'] is int &&
            (row['messengerId'] as int) > 0 &&
            from is Map &&
            from['id'] == row['messengerId'] &&
            row['recipientId'] is int &&
            (row['recipientId'] as int) > 0 &&
            to is Map &&
            to['id'] == row['recipientId'];
      },
    );
  }

  /// Recheck names as well as IDs. A profile may have been renamed while a
  /// draft was open, and only the recipient can set who may message them.
  Future<void> checkMessageRecipient({
    required String token,
    required int viewerId,
    required AniListRef recipient,
    bool fresh = false,
  }) async {
    if (token.trim().isEmpty ||
        viewerId <= 0 ||
        recipient.kind != AniListKind.user ||
        recipient.id <= 0 ||
        recipient.id == viewerId ||
        recipient.name.trim().isEmpty) {
      throw LocalizedStateError(
        '请登录并选择其他用户',
        'Sign in and choose another user.',
      );
    }
    const query = r'''
      query ($id:Int!) {
        Viewer { id }
        User(id:$id) { id name isBlocked isFollower options { restrictMessagesToFollowing } }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': recipient.id},
      fresh: fresh,
    );
    final user = _node(data['User']);
    if (_node(data['Viewer'])['id'] != viewerId ||
        user['id'] != recipient.id ||
        user['name'] != recipient.name) {
      throw LocalizedStateError(
        '账号或收件人已变更，请重新打开主页',
        'Your account or the recipient changed. Reopen the profile.',
      );
    }
    if (user['isBlocked'] == true) {
      throw LocalizedStateError(
        '无法给已屏蔽的用户留言',
        'You cannot message a blocked user.',
      );
    }
    final options = user['options'];
    if (options is Map &&
        options['restrictMessagesToFollowing'] == true &&
        user['isFollower'] != true) {
      throw LocalizedStateError(
        '对方仅接收自己关注的用户的留言',
        'They only accept messages from people they follow.',
      );
    }
  }

  Future<int> sendMessage({
    required String token,
    required int viewerId,
    required AniListRef recipient,
    required String text,
    required bool isPrivate,
    required bool Function() isCurrent,
  }) => _guardWrite(('message', viewerId, recipient.id), () async {
    if (text.trim().runes.length < 2 || text.runes.length > 10000) {
      throw LocalizedArgumentError(
        '留言长度为 2 至 10000 个字符',
        'Use 2 to 10,000 characters.',
      );
    }
    await checkMessageRecipient(
      token: token,
      viewerId: viewerId,
      recipient: recipient,
      fresh: true,
    );
    if (!isCurrent()) {
      throw LocalizedStateError(
        '账号已变更，请重新打开',
        'Your account changed. Reopen this page.',
      );
    }
    const query = r'''
      mutation ($id:Int!, $message:String!, $private:Boolean!) {
        SaveMessageActivity(recipientId:$id,message:$message,private:$private) {
          id recipientId messengerId isPrivate
        }
      }
    ''';
    final AniListJson data;
    try {
      data = await _query(
        query,
        token: token,
        variables: {'id': recipient.id, 'message': text, 'private': isPrivate},
      );
    } on AniListAuthorizationError {
      rethrow;
    } on LocalizedStateError {
      // Never reflect submitted private text in a server-supplied error.
      throw AniListMessageDeliveryUnconfirmed();
    }
    final saved = data['SaveMessageActivity'];
    if (saved is! Map ||
        saved['id'] is! int ||
        (saved['id'] as int) <= 0 ||
        saved['messengerId'] != viewerId ||
        saved['recipientId'] != recipient.id ||
        saved['isPrivate'] != isPrivate) {
      throw AniListMessageDeliveryUnconfirmed();
    }
    return saved['id'] as int;
  });

  Future<void> setActivityPinned({
    required String token,
    required int viewerId,
    required AniListActivityItem post,
    required bool pinned,
    required bool Function() isCurrent,
  }) => _guardWrite(('pin', viewerId), () async {
    if (token.trim().isEmpty || !post.canPin(viewerId)) {
      throw LocalizedStateError(
        '仅可置顶自己的公开动态',
        'Only your own public posts can be pinned.',
      );
    }
    const fields = '''
      __typename
      ... on TextActivity { id isPinned isLocked user { id } }
      ... on ListActivity { id isPinned isLocked user { id } }
    ''';
    bool matches(Object? value) =>
        value is Map &&
        value['id'] == post.id &&
        value['__typename'] ==
            (post.kind == 'list' ? 'ListActivity' : 'TextActivity') &&
        value['user'] is Map &&
        value['user']['id'] == viewerId &&
        value['isLocked'] != true;
    final before = await _query(
      'query (\$id:Int!) { Viewer { id } Activity(id:\$id) { $fields } }',
      token: token,
      variables: {'id': post.id},
      fresh: true,
    );
    final original = before['Activity'];
    if (!isCurrent() ||
        _node(before['Viewer'])['id'] != viewerId ||
        !matches(original)) {
      throw LocalizedStateError(
        '账号或动态已变更，请刷新重试',
        'Your account or the post changed. Refresh and try again.',
      );
    }
    if (original['isPinned'] == pinned) return;
    final data = await _query(
      'mutation (\$id:Int!,\$pinned:Boolean!) { ToggleActivityPin(id:\$id,pinned:\$pinned) { $fields } }',
      token: token,
      variables: {'id': post.id, 'pinned': pinned},
    );
    final result = data['ToggleActivityPin'];
    if (!matches(result) || result['isPinned'] != pinned) {
      throw LocalizedStateError(
        '未能确认置顶状态，请刷新后检查',
        'Could not confirm the pin. Refresh to check.',
      );
    }
  });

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
    bool fresh = false,
  }) async {
    const topicQuery =
        'query (\$id:Int!) { Thread(id:\$id) { $_topicFields body(asHtml:true,htmlVersion:2) } }';
    const query =
        '''
        query (\$id:Int!) {
          Activity(id:\$id) {
            $_activityFields
            $_messageFields
          }
        }
        ''';
    final data = await _query(
      thread ? topicQuery : query,
      token: token,
      variables: {'id': id},
      fresh: fresh,
    );
    final result = _node(data[thread ? 'Thread' : 'Activity']);
    if (result['id'] != id) {
      throw LocalizedStateError('暂不支持该动态类型', 'Unsupported activity type');
    }
    if (result['__typename'] == 'MessageActivity') {
      if (result['isPrivate'] is! bool ||
          (result['isPrivate'] == true && (token?.trim().isEmpty ?? true))) {
        throw LocalizedStateError(
          '无法确认这条留言的可见范围',
          'Could not confirm access to this message.',
        );
      }
      for (final field in ['recipient', 'messenger']) {
        final id = result['${field}Id'];
        if ((result['isPrivate'] == true || result.containsKey('${field}Id')) &&
            (id is! int || id <= 0 || _node(result[field])['id'] != id)) {
          throw LocalizedStateError(
            '无法确认留言的收发双方',
            'Could not confirm the message participants.',
          );
        }
      }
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

  // A server error may include the Markdown submitted in the mutation.
  // Keep authorization and local validation errors, but do not display
  // arbitrary server text for private messages or their replies.
  Future<AniListJson> _writeContent(
    String query, {
    required String token,
    required AniListJson variables,
    required bool isPrivate,
  }) async {
    try {
      return await _query(query, token: token, variables: variables);
    } on AniListAuthorizationError {
      rethrow;
    } on LocalizedStateError {
      if (!isPrivate) rethrow;
      throw LocalizedStateError(
        '未能确认操作结果，请先刷新原帖查看',
        'Could not confirm the change. Refresh the original post to check.',
      );
    }
  }

  Future<AniListActivityItem> postReply({
    required int id,
    required String token,
    required String text,
    required int viewerId,
    required bool isPrivate,
    bool thread = false,
    int? parentId,
  }) async {
    const reply =
        '''
      mutation (\$id:Int!, \$text:String!) {
        result: SaveActivityReply(activityId:\$id,text:\$text) {
          $_replyFields activityId text(asHtml:true,htmlVersion:2)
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
    final data = await _writeContent(
      thread ? comment : reply,
      token: token,
      isPrivate: isPrivate,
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
    if (saved['id'] is! int ||
        (saved['id'] as int) <= 0 ||
        (isPrivate &&
            (saved['activityId'] != id ||
                _node(saved['user'])['id'] != viewerId ||
                saved['text'] is! String))) {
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
        (post.isPrivate && post.kind != 'message') ||
        (root != null && (root.id <= 0 || root.isLocked))) {
      return false;
    }
    if (root?.isPrivate == true &&
        (root!.kind != 'message' ||
            root.author == null ||
            root.recipient == null ||
            (userId != root.author!.id && userId != root.recipient!.id))) {
      return false;
    }
    return switch (post.kind) {
      'text' => root == null,
      'message' =>
        root == null &&
            post.recipient != null &&
            post.recipient!.id > 0 &&
            post.recipient!.id != userId,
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
    bool fresh = false,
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
    const message = r'''
      query ($id:Int!) {
        Viewer { id }
        Activity(id:$id,type:MESSAGE) {
          ... on MessageActivity {
            id user:messenger { id } recipientId isPrivate isLocked text:message(asHtml:false)
          }
        }
      }
    ''';
    const reply = r'''
      query ($id:Int!, $root:Int!) {
        Viewer { id }
        Activity(id:$root) {
          ... on TextActivity { id isLocked }
          ... on ListActivity { id isLocked }
          ... on MessageActivity { id isLocked isPrivate messengerId recipientId }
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
        'message' => message,
        'reply' => reply,
        'comment' => comment,
        _ => throw LocalizedStateError('暂不支持该内容类型', 'Unsupported content type'),
      },
      token: token,
      variables: {'id': post.id, 'root': ?root?.id},
      fresh: fresh,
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
          (root.kind == 'message' &&
              (parent['isPrivate'] != root.isPrivate ||
                  (root.recipient != null &&
                      (parent['recipientId'] != root.recipient?.id ||
                          parent['messengerId'] != root.author?.id))))) {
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
        (post.kind == 'message' &&
            (item['recipientId'] != post.recipient?.id ||
                item['isPrivate'] != post.isPrivate)) ||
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
    required String original,
    required bool Function() isCurrent,
    AniListActivityItem? root,
  }) => _guardWrite(('post', userId, post.likeType, post.id), () async {
    if (!isCurrent() ||
        !canManageOwnContent(userId: userId, post: post, root: root)) {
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
    const message = r'''
      mutation ($id:Int!, $recipient:Int!, $private:Boolean!, $text:String!) {
        result: SaveMessageActivity(id:$id,recipientId:$recipient,private:$private,message:$text) {
          id user:messenger { id } recipientId isPrivate text:message(asHtml:true,htmlVersion:2)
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
    if (post.kind == 'message' &&
        (text.trim().runes.length < 2 || text.runes.length > 10000)) {
      throw LocalizedArgumentError(
        '留言长度为 2 至 10000 个字符',
        'Use 2 to 10,000 characters.',
      );
    }
    // Keep the audience check and Markdown comparison in the same lock as
    // the write. Two editors must not both validate against an old draft.
    final latest = await fetchOwnContent(
      token: token,
      userId: userId,
      post: post,
      root: root,
      fresh: true,
    );
    if (!isCurrent()) throw AniListAuthorizationError();
    if (latest != original) {
      throw LocalizedStateError(
        '原文已更改，请重新打开编辑器',
        'The original has changed. Reopen the editor.',
      );
    }
    final data = await _writeContent(
      switch (post.kind) {
        'text' => activity,
        'message' => message,
        'reply' => reply,
        'comment' => comment,
        _ => throw LocalizedStateError('暂不支持该内容类型', 'Unsupported content type'),
      },
      token: token,
      isPrivate: post.isPrivate || root?.isPrivate == true,
      variables: {
        'id': post.id,
        'root': ?root?.id,
        'text': text,
        if (post.kind == 'message') ...{
          'recipient': post.recipient!.id,
          'private': post.isPrivate,
        },
      },
    );
    final result = _node(data['result'], (
      '未能确认修改结果，请刷新后检查',
      'Could not confirm your changes. Refresh to check.',
    ));
    final body = result[post.kind == 'comment' ? 'comment' : 'text'];
    if (result['id'] != post.id ||
        _node(result['user'])['id'] != userId ||
        (post.kind == 'message' &&
            (result['recipientId'] != post.recipient?.id ||
                result['isPrivate'] != post.isPrivate)) ||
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
  });

  Future<void> deleteOwnContent({
    required String token,
    required int userId,
    required AniListActivityItem post,
    required bool Function() isCurrent,
    AniListActivityItem? root,
  }) => _guardWrite(('post', userId, post.likeType, post.id), () async {
    if (!isCurrent()) throw AniListAuthorizationError();
    await fetchOwnContent(
      token: token,
      userId: userId,
      post: post,
      root: root,
      fresh: true,
    );
    if (!isCurrent()) throw AniListAuthorizationError();
    final mutation = switch (post.kind) {
      'text' || 'message' => 'DeleteActivity',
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
  });

  AniListLike _confirmedLike(Object? row, {int? id}) {
    if (row is AniListJson &&
        (id == null || row['id'] is int && row['id'] == id)) {
      final liked = row['isLiked'];
      final count = row['likeCount'];
      if (liked is bool && count is int && count >= 0) {
        return (isLiked: liked, likeCount: count);
      }
    }
    throw LocalizedStateError('点赞状态未确认', 'Like not confirmed.');
  }

  Future<AniListLike> fetchLikeState({
    required String token,
    required AniListLikeKey key,
  }) async {
    if (token.trim().isEmpty) throw AniListAuthorizationError();
    final (type, id) = key;
    const fields = 'id isLiked likeCount';
    final (entity, selection) = switch (type) {
      AniListLikeType.activity => (
        'Activity',
        '... on ListActivity { $fields } ... on TextActivity { $fields } '
            '... on MessageActivity { $fields }',
      ),
      AniListLikeType.reply => ('ActivityReply', fields),
      AniListLikeType.thread => ('Thread', fields),
      AniListLikeType.comment => (
        'ThreadComment',
        '$fields threadId childComments',
      ),
    };
    final data = await _query(
      'query LikeState(\$id:Int!) { $entity(id:\$id) { $selection } }',
      token: token,
      variables: {'id': id},
      fresh: true,
    );
    final target = data[entity];
    if (type != AniListLikeType.comment) return _confirmedLike(target, id: id);

    // ThreadComment can return the whole branch. Never use a parent's
    // state for a child, or infer "unliked" from incomplete JSON.
    Iterable<AniListJson> matches(Object? rows, int depth, int? thread) sync* {
      if (rows is! List || depth > 8) return;
      for (final row in rows.whereType<AniListJson>()) {
        final root = row['threadId'];
        if (root is! int || root <= 0 || thread != null && root != thread) {
          continue;
        }
        if (row['id'] is int && row['id'] == id) yield row;
        yield* matches(row['childComments'], depth + 1, root);
      }
    }

    return _confirmedLike(matches(target, 0, null).singleOrNull);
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
    return _confirmedLike(data['ToggleLikeV2']);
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
      where: (row) =>
          _reviewIdentityMatches(row) &&
          (row['media'] is! Map || _publicMedia(_node(row['media']))),
    );
  }

  Future<AniListReview> fetchReview(
    int id, {
    String? token,
    bool fresh = false,
  }) async {
    const query =
        'query (\$id:Int!) { Review(id:\$id) { $_reviewFields body(asHtml:true,htmlVersion:2) } }';
    final data = await _query(
      query,
      token: token,
      variables: {'id': id},
      fresh: fresh,
    );
    final row = _node(data['Review']);
    if (!_reviewIdentityMatches(row) || row['id'] != id || id <= 0) {
      throw LocalizedStateError('找不到这篇长评', 'Review not found.');
    }
    return AniListReview.fromGraphQl(row);
  }

  /// AniList accepts only the review ID for deletion. Verify the signed-in
  /// author, title and exact revision the reader confirmed immediately before
  /// sending that irreversible mutation.
  Future<void> deleteReview({
    required String token,
    required int viewerId,
    required AniListReview review,
    required bool Function() isCurrent,
  }) => _guardWrite(('review', viewerId, review.media?.id), () async {
    if (token.trim().isEmpty || !review.canDelete(viewerId) || !isCurrent()) {
      throw LocalizedStateError(
        '只能删除自己的长评',
        'You can only delete your own reviews.',
      );
    }
    const check = r'''
      query ($id:Int!) {
        Viewer { id }
        Review(id:$id) {
          id userId mediaId updatedAt private summary score body(asHtml:true,htmlVersion:2)
        }
      }
    ''';
    final variables = {'id': review.id};
    final data = await _query(
      check,
      token: token,
      variables: variables,
      fresh: true,
    );
    final latest = _node(data['Review']);
    if (_node(data['Viewer'])['id'] != viewerId ||
        latest['userId'] != viewerId ||
        latest['id'] != review.id ||
        latest['mediaId'] != review.media!.id ||
        latest['updatedAt'] != review.updatedAt ||
        latest['private'] != review.isPrivate ||
        latest['score'] != review.score ||
        latest['summary'] is! String ||
        (latest['summary'] as String).trim() != review.summary ||
        latest['body'] is! String ||
        (latest['body'] as String).trim() != review.body ||
        !isCurrent()) {
      throw LocalizedStateError(
        '账号或长评已变更，请刷新后重新确认',
        'Your account or review changed. Refresh before confirming again.',
      );
    }
    const mutation =
        r'mutation ($id:Int!) { DeleteReview(id:$id) { deleted } }';
    final result = await _query(mutation, token: token, variables: variables);
    final deleted = result['DeleteReview'];
    if (deleted is! Map || deleted['deleted'] != true) {
      throw LocalizedStateError(
        '未能确认删除结果，请先刷新长评列表',
        'Deletion could not be confirmed. Refresh the review list first.',
      );
    }
  });

  Future<AniListReview?> findMyReview({
    required int mediaId,
    required int userId,
    required String token,
    bool fresh = false,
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
        Viewer { id }
        Page(page:1,perPage:1) {
          reviews(mediaId:\$media,userId:\$user) { $_reviewFields rawBody:body(asHtml:false) }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'media': mediaId, 'user': userId},
      fresh: fresh,
    );
    final entries = _node(data['Page'])['reviews'];
    if (_node(data['Viewer'])['id'] != userId || entries is! List) {
      throw LocalizedStateError('未能读取已有长评', 'Could not load your review');
    }
    if (entries.isEmpty) return null;
    final row = _node(entries.first);
    final review = AniListReview.fromGraphQl(row);
    if (!_reviewIdentityMatches(row) ||
        review.author?.id != userId ||
        review.media?.id != mediaId ||
        review.id <= 0) {
      throw LocalizedStateError(
        '账号或作品已变更，请重试',
        'The account or title changed. Try again.',
      );
    }
    if (!review.visibilityKnown ||
        review.updatedAt <= 0 ||
        row['rawBody'] is! String ||
        review.rawBody.trim().isEmpty ||
        row['summary'] is! String ||
        row['score'] is! int) {
      throw LocalizedStateError(
        '未能确认长评原文或可见范围，请刷新后重试',
        'Could not confirm the original review or its visibility. Refresh and try again.',
      );
    }
    return review;
  }

  Future<AniListReview> saveReview({
    required String token,
    required int viewerId,
    required int mediaId,
    required String summary,
    required String body,
    required int score,
    required bool isPrivate,
    required AniListReview? previous,
    required bool Function() isCurrent,
  }) => _guardWrite(('review', viewerId, mediaId), () async {
    if (summary.trim().isEmpty ||
        body.trim().isEmpty ||
        score < 0 ||
        score > 100) {
      throw LocalizedArgumentError(
        '请填写长评摘要、正文和 0 到 100 的评分',
        'Enter a summary, review and score from 0 to 100.',
      );
    }
    // The same review may have been created, edited, hidden or removed on
    // another device. Check the original Markdown, even within one second.
    final latest = await findMyReview(
      mediaId: mediaId,
      userId: viewerId,
      token: token,
      fresh: true,
    );
    if (!isCurrent() ||
        latest?.id != previous?.id ||
        latest?.author?.id != previous?.author?.id ||
        latest?.media?.id != previous?.media?.id ||
        latest?.updatedAt != previous?.updatedAt ||
        latest?.summary != previous?.summary ||
        latest?.rawBody != previous?.rawBody ||
        latest?.score != previous?.score ||
        latest?.isPrivate != previous?.isPrivate ||
        latest?.reviewBlocked == true) {
      throw LocalizedStateError(
        '账号或长评已变更，请先保留草稿，再重新打开',
        'Your account or review changed. Keep a copy of your draft and reopen the editor.',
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
    LocalizedStateError uncertain() => LocalizedStateError(
      '未能确认保存结果，请先检查长评列表',
      'Saving could not be confirmed. Check your reviews before retrying.',
    );
    final AniListJson data;
    try {
      data = await _query(
        query,
        token: token,
        variables: {
          'id': ?previous?.id,
          'media': mediaId,
          'summary': summary.trim(),
          'body': body,
          'score': score,
          'private': isPrivate,
        },
      );
    } on AniListAuthorizationError {
      rethrow;
    } on LocalizedStateError {
      // Errors from a remote server may echo private text.
      if (isPrivate || previous?.isPrivate == true) throw uncertain();
      rethrow;
    }
    final row = data['SaveReview'];
    if (row is! AniListJson || !_reviewIdentityMatches(row)) throw uncertain();
    final saved = AniListReview.fromGraphQl(row);
    if (saved.id <= 0 ||
        (previous != null && previous.id != saved.id) ||
        saved.author?.id != viewerId ||
        saved.media?.id != mediaId ||
        row['private'] != isPrivate ||
        saved.body.isEmpty) {
      throw uncertain();
    }
    return saved;
  });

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
    final row = _node(data['RateReview']);
    if (row['id'] != id ||
        row['private'] != false ||
        !_reviewIdentityMatches(row)) {
      throw LocalizedStateError('未能确认评价结果', 'Could not confirm your rating.');
    }
    return AniListReview.fromGraphQl(row);
  }
}
