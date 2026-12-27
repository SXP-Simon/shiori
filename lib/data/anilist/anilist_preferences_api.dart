part of 'anilist_client.dart';

const _viewerPreferenceFields =
    '''
  $_userFields siteUrl bannerImage about(asHtml:false)
  privacy donatorTier donatorBadge
  options {
    titleLanguage staffNameLanguage profileColor
    restrictMessagesToFollowing activityMergeTime
    timezone timezoneName airingNotifications
    notificationOptions { type enabled }
    disabledListActivity { type disabled }
  }
  mediaListOptions { scoreFormat }
''';

mixin _PreferenceQueries on _AniListTransport {
  AniListPreferences _preferences(Object? data, int viewerId) {
    final node = _node(data);
    if (viewerId <= 0 || node['id'] != viewerId) {
      throw LocalizedStateError(
        '账号已变更，请重新打开资料编辑页',
        'The account changed. Reopen the profile editor.',
      );
    }
    if (node['options'] is! Map || !node.containsKey('about')) {
      throw LocalizedStateError(
        '未能读取完整的账号偏好，请刷新后重试',
        'Account preferences are incomplete. Refresh and try again.',
      );
    }
    return AniListPreferences.fromGraphQl(node);
  }

  Future<AniListPreferences> fetchPreferences({
    required String token,
    required int viewerId,
    bool fresh = false,
  }) async {
    if (token.trim().isEmpty || viewerId <= 0) {
      throw AniListAuthorizationError();
    }
    final data = await _query(
      'query ViewerPreferences { Viewer { $_viewerPreferenceFields } }',
      token: token,
      fresh: fresh,
    );
    return _preferences(data['Viewer'], viewerId);
  }

  /// Read back the current viewer before saving. This also makes a retry
  /// after a lost response idempotent when the server has applied the edit.
  Future<AniListPreferences> savePreferences({
    required String token,
    required AniListPreferenceDraft draft,
    required bool Function() isActive,
  }) async {
    final viewerId = draft.base.viewer.id;
    if (!isActive() || token.trim().isEmpty || viewerId <= 0) {
      throw AniListAuthorizationError();
    }
    if (!draft.changed) return draft.base;
    // UpdateUser replaces entire option arrays. Another editor must not
    // preflight against a snapshot from before this write completes.
    return _guardWrite(('preferences', viewerId), () async {
      final latest = await fetchPreferences(
        token: token,
        viewerId: viewerId,
        fresh: true,
      );
      if (!isActive()) throw AniListAuthorizationError();
      final variables = draft.variablesFor(latest);
      if (variables.isEmpty) return latest;

      // Build from enum literals, never from the draft text. Omitted fields,
      // including list options and privacy, must not be reset to null.
      final fields = AniListPreference.values.where(
        (k) => variables.containsKey(k.name),
      );
      final declarations = fields
          .map((k) => '\$${k.name}: ${k.inputType}!')
          .join(', ');
      final inputs = fields.map((k) => '${k.name}: \$${k.name}').join(', ');
      final result = await _query(
        '''
      mutation EditViewer($declarations) {
        UpdateUser($inputs) { $_viewerPreferenceFields }
      }
      ''',
        variables: variables,
        token: token,
      );
      if (!isActive()) throw AniListAuthorizationError();
      return _preferences(result['UpdateUser'], viewerId);
    });
  }

  Future<String> createCustomList({
    required String token,
    required int viewerId,
    required AniListKind kind,
    required String name,
    required bool Function() isActive,
    bool alreadySubmitted = false,
    void Function()? onSubmit,
  }) async {
    if (!kind.isMedia ||
        name.trim().isEmpty ||
        name.contains(RegExp(r'[\u0000-\u001F]'))) {
      throw LocalizedArgumentError('请输入有效的分组名称', 'Enter a valid list name.');
    }
    if (viewerId <= 0 || token.trim().isEmpty || !isActive()) {
      throw AniListAuthorizationError();
    }
    return _guardWrite(('preferences', viewerId), () async {
      final value = name.trim();
      final key = kind == AniListKind.anime ? 'animeList' : 'mangaList';
      final data = await _query(
        '''
      query ListSettings {
        Viewer {
          id mediaListOptions {
            $key { customLists sectionOrder splitCompletedSectionByFormat advancedScoring advancedScoringEnabled }
          }
        }
      }
      ''',
        token: token,
        fresh: true,
      );
      AniListJson readSettings(Object? data) {
        final viewer = _node(data);
        if (viewer['id'] != viewerId || !isActive()) {
          throw AniListAuthorizationError();
        }
        return _node(_node(viewer['mediaListOptions'])[key]);
      }

      final before = readSettings(data['Viewer']);
      final existing = before['customLists'];
      if (!before.containsKey('customLists') ||
          existing != null &&
              (existing is! List || existing.any((e) => e is! String))) {
        throw LocalizedStateError(
          '未能读取原有分组',
          'Could not read your existing lists.',
        );
      }
      final names = (existing as List?)?.cast<String>() ?? const <String>[];
      if (alreadySubmitted && names.contains(value)) return value;
      if (names.any((e) => e.trim().toLowerCase() == value.toLowerCase())) {
        throw LocalizedArgumentError(
          '已有同名分组',
          'A list with this name already exists.',
        );
      }

      onSubmit?.call();
      final result = await _query(
        '''
      mutation AddCustomList(\$options: MediaListOptionsInput!) {
        UpdateUser(${key}Options: \$options) {
          id mediaListOptions { $key { customLists } }
        }
      }
      ''',
        token: token,
        variables: {
          'options': {
            for (final field in [
              'advancedScoring',
              'advancedScoringEnabled',
              'sectionOrder',
              'splitCompletedSectionByFormat',
            ])
              field: ?before[field],
            'customLists': [...names, value],
          },
        },
      );
      final actual = readSettings(result['UpdateUser'])['customLists'];
      if (actual is! List ||
          !actual.contains(value) ||
          !names.every(actual.contains)) {
        throw LocalizedStateError(
          '未能确认最新分组，请刷新列表',
          'Could not confirm the new list. Refresh your lists.',
        );
      }
      return value;
    });
  }

  Future<void> removeFollower({
    required String token,
    required int viewerId,
    required int userId,
  }) async {
    if (userId <= 0 || viewerId <= 0 || userId == viewerId) {
      throw LocalizedArgumentError('无效的关注者', 'Invalid follower');
    }
    final result = await _query(
      r'mutation ($id: Int!) { DeleteFollower(userId:$id) { id isFollower } }',
      variables: {'id': userId},
      token: token,
    );
    final user = _node(result['DeleteFollower']);
    if (user['id'] != userId || user['isFollower'] != false) {
      throw LocalizedStateError(
        '未能确认关注者状态，请刷新后查看',
        'Could not confirm the change. Refresh your followers.',
      );
    }
  }
}
