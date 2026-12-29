import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'catalog.dart';
import 'common.dart';
import 'community.dart';
import 'detail_widgets.dart';
import 'follow_requests.dart';
import 'library.dart';
import 'profile_editor.dart';
import 'profile_identity.dart';
import 'rich_text.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'user_stats.dart';

enum _Connections { following, followers, mutual, received, sent }

class AniListUserScreen extends StatefulWidget {
  const AniListUserScreen({
    super.key,
    required this.controller,
    required this.initial,
    this.section = '',
    this.initialStats,
  });
  final AppController controller;
  final AniListRef initial;
  final String section;
  final AniListStatsSelection? initialStats;
  @override
  State<AniListUserScreen> createState() => _AniListUserScreenState();
}

class _AniListUserScreenState extends State<AniListUserScreen> {
  Map<String, String> _sections(AppLanguage language) => {
    'overview': language.tr('概览', 'Overview'),
    'animelist': language.tr('列表', 'Lists'),
    'favorites': language.tr('喜欢', 'Favorites'),
    'activity': language.tr('动态', 'Activity'),
    'stats': language.tr('统计', 'Stats'),
    'social': language.tr('关注', 'Connections'),
    'reviews': language.tr('长评', 'Reviews'),
    'recommendations': language.tr('推荐', 'Recommendations'),
  };
  String get _initialSection => switch (widget.section) {
    'mangalist' => 'animelist',
    'favourites' => 'favorites',
    _ =>
      _sections(controller.appLanguage).containsKey(widget.section)
          ? widget.section
          : 'overview',
  };
  late String _section = _initialSection;
  late bool _manga = widget.section == 'mangalist';
  late AniListStatsSelection? _stats = widget.initialStats;
  _Connections _connections = _Connections.following;
  int _followersRevision = 0;
  String? _loadedName;
  String get _name => _loadedName ?? widget.initial.name;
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
        oldWidget.initial.name != widget.initial.name) {
      _loadedName = null;
    }
    if (oldWidget.controller != controller ||
        oldWidget.initial.id != widget.initial.id ||
        oldWidget.initial.name != widget.initial.name ||
        oldWidget.section != widget.section ||
        oldWidget.initialStats != widget.initialStats) {
      _section = _initialSection;
      _manga = widget.section == 'mangalist';
      _stats = widget.initialStats;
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
    final url = 'https://anilist.co/user/${Uri.encodeComponent(_name)}';
    return switch (_section) {
      'animelist' => _manga ? '$url/mangalist' : '$url/animelist',
      'stats' => '$url/${_stats?.sitePath ?? 'stats'}',
      'favorites' ||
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
      if (!mounted || target != _target) {
        throw LocalizedStateError('请重新打开主页', 'Reopen this profile');
      }
      final api = controller.anilist;
      final token = controller.anilistToken;
      // A lost response doesn't mean ToggleFollow failed. Read back before
      // retrying so another tap cannot reverse an already successful write.
      if (action != AniListFollowAction.cancel && _verifyToggleFor == target) {
        final latest = await api.fetchUserProfile(id: user.id, token: token);
        if (!mounted || target != _target || latest.user.id != user.id) {
          throw LocalizedStateError('请重新打开主页', 'Reopen this profile');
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
        _ => throw LocalizedStateError(
          '请在收到的申请中处理',
          'Respond in received requests',
        ),
      };
      if (mounted && target == _target) {
        _verifyToggleFor = null;
        setState(() => _followState = result);
      }
    }

    try {
      if (action == null) {
        await submit('');
        if (mounted &&
            target == _target &&
            ModalRoute.of(context)?.isCurrent == true) {
          final result = _followState;
          if (result != null && (result.following || result.requested)) {
            showSuccessToast(
              context,
              result.requested
                  ? context.tr('已发送关注申请', 'Follow request sent')
                  : context.tr('已关注', 'Following'),
            );
          }
        }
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
      if (mounted && target == _target) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted && _followingFor == target) {
        setState(() => _followingFor = null);
      }
    }
  }

  Widget _tabs(BuildContext context, double inset) => NouveauTabs<String>(
    options: _sections(context.appLanguage),
    selected: _section,
    // Equal-width English segments would be as wide as “Recommendations”.
    style: context.isChinese
        ? NouveauTabStyle.segmented
        : NouveauTabStyle.pills,
    padding: EdgeInsets.fromLTRB(inset, 4, inset, 12),
    onSelect: _select,
  );

  @override
  Widget build(BuildContext context) => AniListPageScaffold(
    title: _name,
    actions: [
      NouveauIconButton(
        tooltip: context.tr('分享主页', 'Share profile'),
        onPressed: () => shareAniList(
          context,
          controller,
          title: _name,
          url: _shareUrl,
          subject: context.tr('主页', 'Profile'),
        ),
        icon: const Icon(Icons.share_outlined),
      ),
    ],
    child: AniListResource<AniListUserProfile>(
      key: ValueKey(_profileKey),
      loading: LayoutBuilder(
        builder: (context, box) {
          final inset = aniListInset(box.maxWidth);
          final ref = widget.initial;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _tabs(context, inset),
              Expanded(
                child: switch (_section) {
                  'animelist' => const AniListSkeletonList(
                    item: AniListSkeleton.library(),
                  ),
                  'activity' => const AniListSkeletonList(),
                  'favorites' => const NouveauPosterGridSkeleton(),
                  'reviews' => const AniListSkeletonList(
                    item: AniListSkeleton.review(),
                  ),
                  'social' => const AniListSkeletonList(
                    item: AniListSkeleton.credit(),
                  ),
                  'recommendations' => const AniListSkeletonList(
                    item: AniListSkeleton.recommendation(paired: true),
                  ),
                  _ => ListView(
                    padding: EdgeInsets.fromLTRB(inset, 4, inset, 34),
                    children: [
                      if (_section != 'stats') ...[
                        NouveauVineCard(
                          padding: const EdgeInsets.all(18),
                          child: Row(
                            children: [
                              if (ref.imageUrl.isEmpty)
                                const NouveauStreamingShimmer(
                                  width: 72,
                                  height: 72,
                                  radius: 22,
                                )
                              else
                                AniListPortrait(
                                  ref,
                                  width: 72,
                                  height: 72,
                                  radius: 22,
                                ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (ref.name.isEmpty)
                                      const NouveauSkeletonLine(
                                        fraction: .74,
                                        height: 20,
                                      )
                                    else
                                      Text(
                                        ref.name,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleLarge,
                                      ),
                                    const SizedBox(height: 8),
                                    const NouveauSkeletonLine(
                                      fraction: .55,
                                      height: 24,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      const AniListPanel(
                        child: NouveauParagraphSkeleton(lines: 4),
                      ),
                      const SizedBox(height: 20),
                      const AniListSkeleton.distribution(),
                    ],
                  ),
                },
              ),
            ],
          );
        },
      ),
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
        if (mounted && target == _target) {
          if (before == _followState) _followState = null;
          // A link can have an obsolete name or be a case-insensitive lookup.
          if (data.user.name.isNotEmpty && data.user.name != _name) {
            setState(() => _loadedName = data.user.name);
          }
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
              _tabs(context, inset),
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
                  'stats' => AniListUserStats(
                    controller: controller,
                    profile: profile,
                    initial: _stats,
                    onChanged: (selection) => _stats = selection,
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
      _Connections.following: context.tr('正在关注', 'Following'),
      _Connections.followers: context.tr('关注者', 'Followers'),
      if (self) ...{
        _Connections.received: context.tr('收到的申请', 'Received'),
        _Connections.sent: context.tr('发出的申请', 'Sent'),
      },
      if (signedIn)
        _Connections.mutual: context.tr('共同关注者', 'Mutual followers'),
    };
    final selected = options.containsKey(_connections)
        ? _connections
        : _Connections.following;
    final tabs = NouveauTabs<_Connections>(
      key: PageStorageKey(('connections', id)),
      options: options,
      selected: selected,
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
      onSelect: (value) => setState(() => _connections = value),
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
      requestKey: (
        controller,
        id,
        controller.aniListSession.epoch,
        selected,
        _followersRevision,
      ),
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
      itemBuilder: (context, ref) {
        final card = AniListCreditCard(controller: controller, primary: ref);
        if (!self ||
            selected != _Connections.followers ||
            ref.id <= 0 ||
            ref.id == id) {
          return card;
        }
        final target = _target;
        return Row(
          children: [
            Expanded(child: card),
            NouveauIconButton(
              tooltip: context.isChinese
                  ? '移除关注者 ${ref.name}'
                  : 'Remove follower ${ref.name}',
              icon: const Icon(Icons.person_off_outlined),
              onPressed: () => showAniListFollowAction(
                context: context,
                controller: controller,
                user: ref,
                action: AniListFollowAction.remove,
                submit: (_) async {
                  if (!mounted ||
                      target != _target ||
                      id != controller.anilistUser?.id ||
                      !controller.isAniListAuthenticated) {
                    throw LocalizedStateError(
                      '账号已变更，请重新打开',
                      'Your account changed. Reopen this page.',
                    );
                  }
                  await controller.anilist.removeFollower(
                    token: controller.anilistToken,
                    viewerId: id,
                    userId: ref.id,
                  );
                  if (mounted && target == _target) {
                    setState(() => _followersRevision++);
                  }
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _relationship(AniListRef user, AniListUserProfile profile) {
    if (profile.isBlocked) {
      return NouveauFactPill(label: context.tr('已屏蔽', 'Blocked'));
    }
    final target = _target;
    final shown = _followState;
    final following = shown?.following ?? profile.isFollowing;
    final requested = shown?.requested ?? profile.requested;
    Widget button(String label, IconData icon, [AniListFollowAction? action]) =>
        NouveauTheaterRoutePill(
          label: label,
          icon: icon,
          highlighted: action == AniListFollowAction.unfollow,
          onTap: _followingFor == target
              ? null
              : () {
                  // A second tap before repaint must not bypass confirmation.
                  if (target == _target && shown == _followState) {
                    _follow(user, action);
                  }
                },
        );
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (requested) ...[
          NouveauFactPill(label: context.tr('已申请', 'Requested')),
          button(
            context.tr('撤回申请', 'Withdraw request'),
            Icons.undo_rounded,
            AniListFollowAction.cancel,
          ),
        ] else if (following)
          button(
            context.tr('已关注', 'Following'),
            Icons.person_remove_outlined,
            AniListFollowAction.unfollow,
          )
        else ...[
          button(
            profile.isLocked
                ? context.tr('申请关注', 'Request to follow')
                : context.tr('关注', 'Follow'),
            Icons.person_add_alt_rounded,
          ),
          if (profile.isLocked)
            button(
              context.tr('附言申请', 'Add a note'),
              Icons.edit_note_rounded,
              AniListFollowAction.send,
            ),
        ],
        if (controller.isAniListAuthenticated)
          AniListMessageButton(controller: controller, recipient: user),
        if (profile.isFollower)
          NouveauFactPill(label: context.tr('关注了你', 'Follows you')),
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
    final avatar = AniListRef(
      kind: AniListKind.user,
      id: user.id,
      name: user.name,
      imageUrl: user.avatarUrl,
    );
    return NouveauRefreshIndicator(
      key: ValueKey(_section),
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(inset, 4, inset, 34),
        children: [
          AniListIdentityCard(
            user: user,
            profileColor: profile.profileColor,
            badge: profile.badge,
            createdAt: profile.createdAt,
            actions:
                controller.isAniListAuthenticated &&
                    user.id == controller.anilistUser?.id
                ? NouveauTheaterRoutePill(
                    icon: Icons.edit_outlined,
                    label: context.tr('编辑资料', 'Edit profile'),
                    onTap: () async {
                      final target = _target;
                      final saved = await openAniListEditor(
                        context,
                        controller,
                      );
                      if (saved && mounted && target == _target) {
                        await refresh();
                      }
                    },
                  )
                : _relationship(avatar, profile),
          ),
          const SizedBox(height: 18),
          AniListPanel(
            child: AniListFacts({
              context.tr('动画', 'Anime'): (context.isChinese
                  ? '${user.animeCount} 部'
                  : '${user.animeCount} titles'),
              context.tr('已看', 'Watched'): (context.isChinese
                  ? '${user.episodesWatched} 集'
                  : '${user.episodesWatched} episodes'),
              context.tr('观看时长', 'Time watched'): (context.isChinese
                  ? '${user.daysWatched.toStringAsFixed(1)} 天'
                  : '${user.daysWatched.toStringAsFixed(1)} days'),
              context.tr('动画均分', 'Mean anime score'): user.meanScore
                  .toStringAsFixed(1),
              context.tr('漫画', 'Manga'): (context.isChinese
                  ? '${profile.mangaCount} 部'
                  : '${profile.mangaCount} titles'),
              context.tr('已读', 'Read'): (context.isChinese
                  ? '${profile.chapters} 话'
                  : '${profile.chapters} chapters'),
              context.tr('已读卷数', 'Volumes read'): (context.isChinese
                  ? '${profile.volumes} 卷'
                  : '${profile.volumes} volumes'),
              context.tr('漫画均分', 'Mean manga score'): profile.mangaScore
                  .toStringAsFixed(1),
            }),
          ),
          if (profile.about.isNotEmpty) ...[
            const SizedBox(height: 22),
            PrismSectionHeader(
              title: context.tr('个人简介', 'About'),
              icon: Icons.person_outline_rounded,
            ),
            const SizedBox(height: 10),
            AniListRichText(
              controller: controller,
              source: profile.about,
              privateMessage: profile.isLocked,
              expandable: true,
            ),
          ],
          const SizedBox(height: 20),
          PrismGroupedCard(
            children: [
              for (final (section, icon, label) in [
                (
                  'animelist',
                  Icons.bookmark_outline_rounded,
                  context.tr('作品列表', 'Lists'),
                ),
                (
                  'stats',
                  Icons.bar_chart_rounded,
                  context.tr('观看与阅读统计', 'Anime & manga stats'),
                ),
                (
                  'favorites',
                  Icons.favorite_border_rounded,
                  context.tr('喜欢的作品与人物', 'Favorites'),
                ),
                (
                  'activity',
                  Icons.forum_outlined,
                  context.tr('最近动态', 'Recent activity'),
                ),
                (
                  'reviews',
                  Icons.rate_review_outlined,
                  context.tr('发布的长评', 'Reviews'),
                ),
                (
                  'recommendations',
                  Icons.auto_awesome_outlined,
                  context.tr('推荐的作品', 'Recommendations'),
                ),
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
      ),
    );
  }
}
