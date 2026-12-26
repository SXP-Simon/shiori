import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'catalog.dart';
import 'common.dart';
import 'community.dart';
import 'detail_widgets.dart';
import 'discover.dart';
import 'follow_requests.dart';
import 'library.dart';
import 'navigation.dart';
import 'rich_text.dart';

enum _Connections { following, followers, mutual, received, sent }

class AniListUserScreen extends StatefulWidget {
  const AniListUserScreen({
    super.key,
    required this.controller,
    required this.initial,
    this.section = '',
  });
  final AppController controller;
  final AniListRef initial;
  final String section;
  @override
  State<AniListUserScreen> createState() => _AniListUserScreenState();
}

class _AniListUserScreenState extends State<AniListUserScreen> {
  static const _sections = {
    'overview': '概览',
    'animelist': '列表',
    'favorites': '喜欢',
    'activity': '动态',
    'stats': '统计',
    'social': '关注',
    'reviews': '长评',
    'recommendations': '推荐',
  };
  String get _initialSection => switch (widget.section) {
    'mangalist' => 'animelist',
    'favourites' => 'favorites',
    _ => _sections.containsKey(widget.section) ? widget.section : 'overview',
  };
  late String _section = _initialSection;
  late bool _manga = widget.section == 'mangalist';
  _Connections _connections = _Connections.following;
  Object? _followingFor;
  Object? _verifyToggleFor;
  ({bool following, bool requested})? _followState;
  AppController get controller => widget.controller;
  Object get _profileKey =>
      (controller, widget.initial.id, widget.initial.name);
  Object get _target => (_profileKey, controller.aniListSession.epoch);

  @override
  void didUpdateWidget(covariant AniListUserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller ||
        oldWidget.initial.id != widget.initial.id ||
        oldWidget.initial.name != widget.initial.name ||
        oldWidget.section != widget.section) {
      _section = _initialSection;
      _manga = widget.section == 'mangalist';
      _connections = _Connections.following;
      _verifyToggleFor = null;
      _followState = null;
    }
  }

  void _select(String section) {
    FocusScope.of(context).unfocus();
    setState(() => _section = section);
  }

  String get _shareUrl {
    final url = widget.initial.siteUrl;
    return switch (_section) {
      'animelist' => _manga ? '$url/mangalist' : '$url/animelist',
      'favorites' ||
      'stats' ||
      'social' ||
      'reviews' ||
      'recommendations' => '$url/$_section',
      _ => url,
    };
  }

  Future<void> _follow(AniListRef user, [AniListFollowAction? action]) async {
    final target = _target;
    if (user.id <= 0 ||
        !await requireAniListAccount(context, controller) ||
        !mounted ||
        target != _target ||
        user.id == controller.anilistUser?.id ||
        _followingFor == target) {
      return;
    }
    setState(() => _followingFor = target);

    Future<void> submit(String note) async {
      if (!mounted || target != _target) throw StateError('请重新打开主页');
      final api = controller.anilist;
      final token = controller.anilistToken;
      // A lost response doesn't mean ToggleFollow failed. Read back before
      // retrying so another tap cannot reverse an already successful write.
      if (action != AniListFollowAction.cancel && _verifyToggleFor == target) {
        final latest = await api.fetchUserProfile(id: user.id, token: token);
        if (!mounted || target != _target || latest.user.id != user.id) {
          throw StateError('请重新打开主页');
        }
        if (latest.requested ||
            latest.isFollowing != (action == AniListFollowAction.unfollow)) {
          _verifyToggleFor = null;
          setState(
            () => _followState = (
              following: latest.isFollowing,
              requested: latest.requested,
            ),
          );
          return;
        }
      }
      if (action != AniListFollowAction.cancel) _verifyToggleFor = target;
      final result = await switch (action) {
        AniListFollowAction.cancel => api.cancelFollowRequest(
          userId: user.id,
          token: token,
        ),
        AniListFollowAction.send => api.sendFollowRequest(
          userId: user.id,
          token: token,
          note: note,
        ),
        null || AniListFollowAction.unfollow => api.toggleFollow(
          userId: user.id,
          token: token,
        ),
        _ => throw StateError('请在收到的申请中处理'),
      };
      if (mounted && target == _target) {
        _verifyToggleFor = null;
        setState(() => _followState = result);
      }
    }

    try {
      if (action == null) {
        await submit('');
      } else {
        await showAniListFollowAction(
          context: context,
          controller: controller,
          user: user,
          action: action,
          submit: submit,
        );
      }
    } catch (e) {
      if (mounted && target == _target) aniListToast(context, aniListError(e));
    } finally {
      if (mounted && _followingFor == target) {
        setState(() => _followingFor = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AniListPageScaffold(
    title: widget.initial.name,
    actions: [
      IconButton(
        tooltip: '分享主页',
        onPressed: () => shareAniList(
          context,
          controller,
          title: widget.initial.name,
          url: _shareUrl,
          subject: '主页',
        ),
        icon: const Icon(Icons.share_outlined),
      ),
    ],
    child: AniListResource<AniListUserProfile>(
      key: ValueKey(_profileKey),
      controller: controller,
      load: () async {
        final initial = widget.initial;
        final target = _target;
        final before = _followState;
        final data = await controller.anilist.fetchUserProfile(
          id: initial.id > 0 ? initial.id : null,
          name: initial.id > 0 ? null : initial.name,
          token: controller.anilistToken,
        );
        if (mounted && target == _target && before == _followState) {
          _followState = null;
        }
        return data;
      },
      builder: (context, profile, refresh) => LayoutBuilder(
        builder: (context, box) {
          final inset = aniListInset(box.maxWidth);
          final id = profile.user.id;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AniListTabs<String>(
                values: _sections,
                value: _section,
                segmented: true,
                padding: EdgeInsets.fromLTRB(inset, 4, inset, 12),
                onChanged: _select,
              ),
              Expanded(
                child: switch (_section) {
                  'animelist' => AniListLibrary(
                    controller: controller,
                    userId: id,
                    initialManga: _manga,
                    onKindChanged: (kind) =>
                        setState(() => _manga = kind == AniListKind.manga),
                  ),
                  'favorites' => AniListFavourites(
                    controller: controller,
                    userId: id,
                  ),
                  'activity' => AniListFeed(controller: controller, userId: id),
                  'recommendations' => AniListRecommendations(
                    controller: controller,
                    userId: id,
                  ),
                  'reviews' => AniListReviews(
                    controller: controller,
                    userId: id,
                  ),
                  'social' => _social(id, inset),
                  _ => _overview(context, profile, refresh, inset),
                },
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _social(int id, double inset) {
    final signedIn = controller.isAniListAuthenticated;
    final self = signedIn && id > 0 && id == controller.anilistUser?.id;
    final options = {
      _Connections.following: '正在关注',
      _Connections.followers: '关注者',
      if (self) ...{_Connections.received: '收到的申请', _Connections.sent: '发出的申请'},
      if (signedIn) _Connections.mutual: '共同关注者',
    };
    final selected = options.containsKey(_connections)
        ? _connections
        : _Connections.following;
    final tabs = AniListTabs<_Connections>(
      key: PageStorageKey(('connections', id)),
      values: options,
      value: selected,
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
      onChanged: (value) => setState(() => _connections = value),
    );
    if (selected == _Connections.received || selected == _Connections.sent) {
      return AniListFollowRequests(
        controller: controller,
        viewerId: id,
        sent: selected == _Connections.sent,
        header: tabs,
      );
    }
    return AniListPagedView<AniListRef>(
      requestKey: (id, controller.aniListSession.epoch, selected),
      columns: true,
      header: tabs,
      load: (page) => selected == _Connections.mutual
          ? controller.anilist.fetchMutualFollowers(
              userId: id,
              page: page,
              token: controller.anilistToken,
            )
          : controller.anilist.fetchConnections(
              userId: id,
              followers: selected == _Connections.followers,
              page: page,
              token: controller.anilistToken,
            ),
      itemBuilder: (context, ref) =>
          AniListCreditCard(controller: controller, primary: ref),
    );
  }

  Widget _relationship(AniListRef user, AniListUserProfile profile) {
    if (controller.isAniListAuthenticated &&
        user.id == controller.anilistUser?.id) {
      return const NouveauFactPill(label: '我的主页');
    }
    final target = _target;
    final following = _followState?.following ?? profile.isFollowing;
    final requested = _followState?.requested ?? profile.requested;
    Widget button(String label, IconData icon, [AniListFollowAction? action]) =>
        NouveauTheaterRoutePill(
          label: label,
          icon: icon,
          highlighted: action == AniListFollowAction.unfollow,
          onTap: _followingFor == target
              ? null
              : () {
                  if (target == _target) _follow(user, action);
                },
        );
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (requested) ...[
          const NouveauFactPill(label: '已申请'),
          button('撤回申请', Icons.undo_rounded, AniListFollowAction.cancel),
        ] else if (following)
          button(
            '已关注',
            Icons.person_remove_outlined,
            AniListFollowAction.unfollow,
          )
        else ...[
          button(
            profile.isLocked ? '申请关注' : '关注',
            Icons.person_add_alt_rounded,
          ),
          if (profile.isLocked)
            button('附言申请', Icons.edit_note_rounded, AniListFollowAction.send),
        ],
        if (profile.isFollower) const NouveauFactPill(label: '关注了你'),
      ],
    );
  }

  Widget _overview(
    BuildContext context,
    AniListUserProfile profile,
    Future<void> Function() refresh,
    double inset,
  ) {
    final user = profile.user;
    final text = Theme.of(context).textTheme;
    final avatar = AniListRef(
      kind: AniListKind.user,
      id: user.id,
      name: user.name,
      imageUrl: user.avatarUrl,
    );
    final stats = _section == 'stats';
    void browse(AniListKind kind, String genre) => pushAniListPage(
      context,
      AniListPageScaffold(
        title: genre,
        child: AniListDiscover(
          controller: controller,
          initialKind: kind,
          initialQuery: {'genre': genre},
        ),
      ),
    );
    return RefreshIndicator(
      key: ValueKey(_section),
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(inset, 4, inset, 34),
        children: [
          if (!stats) ...[
            NouveauVineCard(
              padding: EdgeInsets.zero,
              showVine: user.bannerUrl.isEmpty,
              child: Column(
                children: [
                  if (user.bannerUrl.isNotEmpty)
                    SizedBox(
                      height: 126,
                      width: double.infinity,
                      child: NouveauNetworkImage(url: user.bannerUrl),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        PrismPress(
                          onTap: user.avatarUrl.isEmpty
                              ? null
                              : () => showAniListImage(
                                  context,
                                  user.avatarUrl,
                                  user.name,
                                ),
                          child: AniListPortrait(
                            avatar,
                            width: 72,
                            height: 72,
                            radius: 22,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(user.name, style: text.titleLarge),
                              const SizedBox(height: 8),
                              _relationship(avatar, profile),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],
          AniListPanel(
            child: AniListFacts({
              '动画': '${user.animeCount} 部',
              '已看': '${user.episodesWatched} 集',
              '观看时长': '${user.daysWatched.toStringAsFixed(1)} 天',
              '动画均分': user.meanScore.toStringAsFixed(1),
              '漫画': '${profile.mangaCount} 部',
              '已读': '${profile.chapters} 话',
              '漫画均分': profile.mangaScore.toStringAsFixed(1),
            }),
          ),
          if (!stats && profile.about.isNotEmpty) ...[
            const SizedBox(height: 22),
            const PrismSectionHeader(
              title: '个人简介',
              icon: Icons.person_outline_rounded,
            ),
            const SizedBox(height: 10),
            AniListRichText(
              controller: controller,
              source: profile.about,
              expandable: true,
            ),
          ],
          if (!stats) ...[
            const SizedBox(height: 20),
            PrismGroupedCard(
              children: [
                for (final (section, icon, label) in const [
                  ('animelist', Icons.bookmark_outline_rounded, '作品列表'),
                  ('favorites', Icons.favorite_border_rounded, '喜欢的作品与人物'),
                  ('activity', Icons.forum_outlined, '最近动态'),
                  ('reviews', Icons.rate_review_outlined, '发布的长评'),
                  ('recommendations', Icons.auto_awesome_outlined, '推荐的作品'),
                ])
                  PrismListRow(
                    leading: PrismGlyphBadge(icon: icon),
                    title: label,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _select(section),
                  ),
              ],
            ),
          ],
          if (stats && profile.animeGenres.isNotEmpty) ...[
            const SizedBox(height: 22),
            AniListDistribution(
              title: '动画题材',
              values: profile.animeGenres,
              onTap: (s) => browse(AniListKind.anime, s),
            ),
          ],
          if (stats && profile.mangaGenres.isNotEmpty) ...[
            const SizedBox(height: 22),
            AniListDistribution(
              title: '漫画题材',
              values: profile.mangaGenres,
              onTap: (s) => browse(AniListKind.manga, s),
            ),
          ],
        ],
      ),
    );
  }
}
