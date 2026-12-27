const aniListNotificationGroups = <String, List<String>>{
  'social': [
    'ACTIVITY_REPLY',
    'ACTIVITY_MESSAGE',
    'ACTIVITY_MENTION',
    'ACTIVITY_REPLY_SUBSCRIBED',
    'THREAD_COMMENT_MENTION',
    'THREAD_SUBSCRIBED',
    'THREAD_COMMENT_REPLY',
  ],
  'likes': [
    'ACTIVITY_LIKE',
    'ACTIVITY_REPLY_LIKE',
    'THREAD_LIKE',
    'THREAD_COMMENT_LIKE',
  ],
  'following': ['FOLLOWING', 'FOLLOW_REQUEST', 'FOLLOW_REQUEST_ACCEPTED'],
  'airing': ['AIRING'],
  'moderation': [
    'MEDIA_SUBMISSION_UPDATE',
    'STAFF_SUBMISSION_UPDATE',
    'CHARACTER_SUBMISSION_UPDATE',
  ],
  'titles': [
    'RELATED_MEDIA_ADDITION',
    'MEDIA_DATA_CHANGE',
    'MEDIA_MERGE',
    'MEDIA_DELETION',
  ],
};
