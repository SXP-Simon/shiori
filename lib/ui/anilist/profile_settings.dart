part of 'profile_editor.dart';

String _fieldName(BuildContext context, _Field key) => switch (key) {
  _Field.about => context.tr('个人简介', 'About'),
  _Field.profileColor => context.tr('主页颜色', 'Profile color'),
  _Field.donatorBadge => context.tr('赞助者徽章', 'Supporter badge'),
  _Field.titleLanguage => context.tr('作品标题', 'Title language'),
  _Field.staffNameLanguage => context.tr(
    '角色与演职员姓名',
    'Character and staff names',
  ),
  _Field.airingNotifications => context.tr('追番开播提醒', 'Airing reminders'),
  _Field.restrictMessagesToFollowing => context.tr(
    '仅允许我关注的人留言',
    'Messages only from people I follow',
  ),
  _Field.activityMergeTime => context.tr('合并连续动态', 'Merge list activity'),
  _Field.disabledListActivity => context.tr('列表动态', 'List activity'),
  _Field.notificationOptions => context.tr('通知', 'Notifications'),
};

String _colorName(BuildContext context, String key) => switch (key) {
  'blue' => context.tr('蓝色', 'Blue'),
  'purple' => context.tr('紫色', 'Purple'),
  'pink' => context.tr('粉色', 'Pink'),
  'orange' => context.tr('橙色', 'Orange'),
  'red' => context.tr('红色', 'Red'),
  'green' => context.tr('绿色', 'Green'),
  'gray' => context.tr('灰色', 'Gray'),
  _ => key,
};

String _describe(BuildContext context, _Field key, Object? value) {
  if (value == null || value == '') return context.tr('未设置', 'Not set');
  if (value is bool) {
    return value ? context.tr('开启', 'On') : context.tr('关闭', 'Off');
  }
  if (value is Map) return context.tr('可用选项已变更', 'Available options changed');
  if (key == _Field.profileColor) return _colorName(context, value.toString());
  if (key == _Field.activityMergeTime && value is int) {
    if (value == 0) return context.tr('从不合并', 'Never');
    if (value > 20160) return context.tr('始终合并', 'Always');
    if (value % 1440 == 0) {
      final days = value ~/ 1440;
      return context.isChinese
          ? '$days 天内'
          : (days == 1 ? 'Within 1 day' : 'Within $days days');
    }
    if (value % 60 == 0) {
      final hours = value ~/ 60;
      return context.isChinese
          ? '$hours 小时内'
          : (hours == 1 ? 'Within 1 hour' : 'Within $hours hours');
    }
    return context.isChinese ? '$value 分钟内' : 'Within $value min';
  }
  if (key != _Field.titleLanguage && key != _Field.staffNameLanguage) {
    return value.toString();
  }
  return switch (value) {
    'ROMAJI' => context.tr('罗马字', 'Romaji'),
    'ROMAJI_WESTERN' => context.tr('罗马字（名在前）', 'Romaji, given name first'),
    'ENGLISH' => context.tr('英语', 'English'),
    'NATIVE' => context.tr('原文', 'Native'),
    'ROMAJI_STYLISED' => context.tr('罗马字（原版样式）', 'Romaji, stylized'),
    'ENGLISH_STYLISED' => context.tr('英语（原版样式）', 'English, stylized'),
    'NATIVE_STYLISED' => context.tr('原文（原版样式）', 'Native, stylized'),
    _ => value.toString(),
  };
}

String _alertLabel(BuildContext context, String type) => switch (type) {
  'ACTIVITY_REPLY' => context.tr('回复我的动态', 'Replies to my activities'),
  'ACTIVITY_MESSAGE' => context.tr('收到留言', 'New messages'),
  'ACTIVITY_MENTION' => context.tr('在动态中提到我', 'Activity mentions'),
  'ACTIVITY_REPLY_SUBSCRIBED' => context.tr(
    '订阅的动态有新回复',
    'Replies to subscribed activities',
  ),
  'THREAD_COMMENT_MENTION' => context.tr('在讨论中提到我', 'Forum mentions'),
  'THREAD_SUBSCRIBED' => context.tr(
    '订阅的讨论有新评论',
    'Comments on subscribed threads',
  ),
  'THREAD_COMMENT_REPLY' => context.tr('回复我的评论', 'Replies to my comments'),
  'ACTIVITY_LIKE' => context.tr('点赞我的动态', 'Activity likes'),
  'ACTIVITY_REPLY_LIKE' => context.tr('点赞我的回复', 'Reply likes'),
  'THREAD_LIKE' => context.tr('点赞我的帖子', 'Thread likes'),
  'THREAD_COMMENT_LIKE' => context.tr('点赞我的评论', 'Comment likes'),
  'FOLLOWING' => context.tr('新增关注者', 'New followers'),
  'FOLLOW_REQUEST' => context.tr('收到关注申请', 'Follow requests'),
  'FOLLOW_REQUEST_ACCEPTED' => context.tr('关注申请获准', 'Accepted requests'),
  'AIRING' => context.tr('新集数播出', 'New episodes'),
  'MEDIA_SUBMISSION_UPDATE' => context.tr('作品投稿进度', 'Title submissions'),
  'STAFF_SUBMISSION_UPDATE' => context.tr('演职员投稿进度', 'Staff submissions'),
  'CHARACTER_SUBMISSION_UPDATE' => context.tr(
    '角色投稿进度',
    'Character submissions',
  ),
  'RELATED_MEDIA_ADDITION' => context.tr('新增关联作品', 'New related titles'),
  'MEDIA_DATA_CHANGE' => context.tr('资料变更', 'Metadata changes'),
  'MEDIA_MERGE' => context.tr('条目合并', 'Merged entries'),
  'MEDIA_DELETION' => context.tr('条目移除', 'Removed entries'),
  _ => type,
};

extension on _ProfileFormState {
  Widget _group(
    String title,
    IconData icon,
    List<Widget> options, {
    String? caption,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PrismSectionHeader(title: title, icon: icon),
        if (caption != null) ...[
          const SizedBox(height: 5),
          Text(
            caption,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.nouveau.scheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 10),
        PrismGroupedCard(children: options),
      ],
    ),
  );

  Widget _toggle(
    String label,
    bool value,
    ValueChanged<bool> onChanged, {
    String? description,
  }) => MergeSemantics(
    child: InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 7, 10, 7),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodyMedium),
                  if (description != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );

  Widget _switch(_Field key, {String? description}) => _toggle(
    _fieldName(context, key),
    _draft[key]! as bool,
    (value) => _change(() => _draft.set(key, value)),
    description: description,
  );

  Widget _select(_Field key, List<Object> options) {
    final value = _draft[key]!;
    final label = _fieldName(context, key);
    return PrismListRow(
      title: label,
      subtitle: _describe(context, key, value),
      trailing: const Icon(Icons.unfold_more_rounded, size: 19),
      onTap: () async {
        final choice = await showNouveauGlassBottomSheet<Object>(
          context: context,
          title: label,
          titleIcon: Icons.tune_rounded,
          child: ListenableBuilder(
            listenable: _controller.aniListSession,
            builder: (sheet, _) {
              if (!_current) {
                return Text(
                  sheet.tr('账号已变更，请关闭', 'Account changed. Close this sheet.'),
                );
              }
              return Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final option in {...options, value})
                      ListTile(
                        title: Text(_describe(sheet, key, option)),
                        selected: option == value,
                        trailing: option == value
                            ? const Icon(Icons.check_rounded)
                            : null,
                        onTap: () => Navigator.pop(sheet, option),
                      ),
                  ],
                ),
              );
            },
          ),
        );
        if (choice != null) _change(() => _draft.set(key, choice));
      },
    );
  }

  List<Widget> _preferences(BuildContext context) {
    final activity = _draft.flags(_Field.disabledListActivity);
    final languages = [
      if (_draft[_Field.titleLanguage] != null)
        _select(_Field.titleLanguage, const [
          'ROMAJI',
          'ENGLISH',
          'NATIVE',
          'ROMAJI_STYLISED',
          'ENGLISH_STYLISED',
          'NATIVE_STYLISED',
        ]),
      if (_draft[_Field.staffNameLanguage] != null)
        _select(_Field.staffNameLanguage, const [
          'ROMAJI',
          'ROMAJI_WESTERN',
          'NATIVE',
        ]),
    ];
    final sharing = [
      if (_draft[_Field.restrictMessagesToFollowing] is bool)
        _switch(_Field.restrictMessagesToFollowing),
      if (_draft[_Field.activityMergeTime] is int)
        _select(_Field.activityMergeTime, const [
          0,
          5,
          15,
          30,
          60,
          180,
          360,
          720,
          1440,
          2880,
          10080,
          20160,
          20161,
        ]),
    ];
    return [
      if (languages.isNotEmpty)
        _group(
          context.tr('显示语言', 'Display languages'),
          Icons.translate_rounded,
          languages,
          caption: context.tr(
            '应用于下一次载入的 AniList 条目。',
            'Applies when AniList entries are next loaded.',
          ),
        ),
      if (sharing.isNotEmpty)
        _group(
          context.tr('留言与动态', 'Messages and activity'),
          Icons.chat_bubble_outline_rounded,
          sharing,
        ),
      if (activity.isNotEmpty)
        _group(
          _fieldName(context, _Field.disabledListActivity),
          Icons.dynamic_feed_rounded,
          [
            for (final status in AniListMediaStatus.values)
              if (activity[status.apiValue] case final bool disabled)
                _toggle(
                  _activityLabel(status),
                  !disabled,
                  (enabled) => _change(
                    () => _draft.setFlag(
                      _Field.disabledListActivity,
                      status.apiValue,
                      !enabled,
                    ),
                  ),
                ),
          ],
          caption: context.tr(
            '为以下状态的列表更新生成动态。私密记录仍保持私密。',
            'Create activity for the selected list updates. Private entries stay private.',
          ),
        ),
      _group(context.tr('账号', 'Account'), Icons.person_outline_rounded, [
        if (_draft.base.privacy.isNotEmpty)
          PrismListRow(
            title: context.tr('主页可见范围', 'Profile visibility'),
            subtitle: switch (_draft.base.privacy) {
              'PUBLIC' => context.tr('公开', 'Public'),
              'SEMI_PUBLIC' => context.tr('半公开', 'Semi-public'),
              'PRIVATE' => context.tr('私密', 'Private'),
              'FOLLOWER_REQUESTS' => context.tr(
                '需要申请关注',
                'Follow requests required',
              ),
              _ => _draft.base.privacy,
            },
          ),
        if (_draft.base.timezone.isNotEmpty)
          PrismListRow(
            title: context.tr('时区', 'Time zone'),
            subtitle: _draft.base.timezone,
          ),
        _website(
          context,
          'account',
          context.tr('管理账号', 'Manage account'),
          Icons.open_in_browser_rounded,
        ),
      ]),
    ];
  }

  String _activityLabel(AniListMediaStatus status) => switch (status) {
    AniListMediaStatus.current => context.tr('在看或在读', 'Watching or reading'),
    AniListMediaStatus.planning => context.tr('计划观看或阅读', 'Planning'),
    AniListMediaStatus.completed => context.tr('已完成', 'Completed'),
    AniListMediaStatus.paused => context.tr('暂停', 'Paused'),
    AniListMediaStatus.dropped => context.tr('放弃', 'Dropped'),
    AniListMediaStatus.repeating => context.tr(
      '重温或重读',
      'Rewatching or rereading',
    ),
  };

  List<Widget> _notifications(BuildContext context) {
    final options = _draft.flags(_Field.notificationOptions);
    final titles = {
      'social': (context.tr('互动', 'Social'), Icons.forum_outlined),
      'likes': (context.tr('点赞', 'Likes'), Icons.favorite_outline_rounded),
      'following': (context.tr('关注', 'Follows'), Icons.people_outline_rounded),
      'airing': (context.tr('开播', 'Airing'), Icons.live_tv_rounded),
      'moderation': (
        context.tr('资料审核', 'Submissions'),
        Icons.fact_check_outlined,
      ),
      'titles': (
        context.tr('作品更新', 'Title updates'),
        Icons.auto_stories_outlined,
      ),
    };
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(
          context.tr(
            '这些开关控制 AniList 站内通知，不会开启系统推送。',
            'These settings affect your AniList inbox. They do not enable device notifications.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      if (_draft[_Field.airingNotifications] is bool)
        _group(context.tr('追番', 'Watch list'), Icons.calendar_today_outlined, [
          _switch(
            _Field.airingNotifications,
            description: context.tr(
              '为正在看的动画开启提醒',
              'Get reminders for anime you are watching.',
            ),
          ),
        ]),
      for (final MapEntry(:key, :value) in aniListNotificationGroups.entries)
        if (value.any(options.containsKey))
          _group(titles[key]!.$1, titles[key]!.$2, [
            for (final type in value)
              if (options.containsKey(type))
                _toggle(
                  _alertLabel(context, type),
                  options[type]!,
                  (enabled) => _change(
                    () => _draft.setFlag(
                      _Field.notificationOptions,
                      type,
                      enabled,
                    ),
                  ),
                ),
          ]),
      if (options.isEmpty)
        _website(
          context,
          'notifications',
          context.tr('管理站内通知', 'Manage alerts'),
          Icons.notifications_outlined,
        ),
    ];
  }
}
