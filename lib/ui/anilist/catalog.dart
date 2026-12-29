import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'community.dart';
import 'detail_widgets.dart';
import 'discover.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'navigation.dart';

part 'media_recommendations.dart';

enum AniListMediaTab {
  characters('角色与声优', 'Characters & voices', Icons.people_outline_rounded),
  staff('制作人员', 'Staff', Icons.movie_creation_outlined),
  reviews('长评', 'Reviews', Icons.rate_review_outlined),
  stats('统计', 'Stats', Icons.bar_chart_rounded),
  social('动态与讨论', 'Activity & discussions', Icons.forum_outlined),
  recommendations('社区推荐', 'Community picks', Icons.auto_awesome_outlined);

  const AniListMediaTab(this._zh, this._en, this.icon);
  final String _zh;
  final String _en;
  String label(BuildContext context) => context.tr(_zh, _en);
  final IconData icon;
}

class AniListMediaSectionScreen extends StatefulWidget {
  const AniListMediaSectionScreen({
    super.key,
    required this.controller,
    required this.media,
    required this.tab,
    this.initialCharacters,
    this.initialStaff,
    this.recommendationBlocked,
    this.reviewBlocked,
  });
  final AppController controller;
  final AniListRef media;
  final AniListMediaTab tab;
  final List<AniListCharacterItem>? initialCharacters;
  final List<AniListRef>? initialStaff;
  final bool? recommendationBlocked;
  final bool? reviewBlocked;

  @override
  State<AniListMediaSectionScreen> createState() =>
      _AniListMediaSectionScreenState();
}

class _AniListMediaSectionScreenState extends State<AniListMediaSectionScreen> {
  String _language = 'JAPANESE';
  String _role = '';
  AppController get controller => widget.controller;
  AniListRef get media => widget.media;

  // Direct links can skip the overview that supplies the title and the
  // per-media publishing restrictions. Never assume permissions on that path.
  Widget _communitySection({required bool reviews}) {
    Widget section(AniListRef work, bool blocked) => reviews
        ? AniListReviews(
            controller: controller,
            mediaId: work.id,
            writableMedia: blocked ? null : work,
          )
        : _MediaRecommendations(
            key: ValueKey((controller.aniListSession.epoch, work.id)),
            controller: controller,
            media: work,
            blocked: blocked,
          );
    final blocked = reviews
        ? widget.reviewBlocked
        : widget.recommendationBlocked;
    if (blocked != null) return section(media, blocked);
    return AniListResource<AniListMediaInfo>(
      loading: AniListSkeletonList(
        item: reviews
            ? const AniListSkeleton.review()
            : const AniListSkeleton.recommendation(),
      ),
      controller: controller,
      load: () async {
        final work = await controller.anilist.fetchMedia(
          id: media.id,
          token: controller.anilistToken,
        );
        if (work == null) {
          throw LocalizedStateError('找不到这部作品', 'Title not found');
        }
        return work;
      },
      builder: (_, work, _) => section(
        work.ref,
        reviews
            ? work.details.reviewBlocked
            : work.details.recommendationBlocked,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    final label =
        media.kind == AniListKind.manga && tab == AniListMediaTab.characters
        ? context.tr('角色', 'Characters')
        : tab.label(context);
    return AniListPageScaffold(
      title: media.name.isEmpty ? label : '$label · ${media.name}',
      actions: [
        if (media.name.isEmpty)
          IconButton(
            tooltip: context.tr('作品详情', 'Details'),
            onPressed: () => openAniListRef(context, controller, media),
            icon: const Icon(Icons.auto_stories_outlined),
          ),
      ],
      child: ListenableBuilder(
        listenable: controller.aniListSession,
        builder: (context, _) {
          final epoch = controller.aniListSession.epoch;
          final token = controller.anilistToken;
          return switch (tab) {
            AniListMediaTab.characters => LayoutBuilder(
              builder: (context, box) {
                final isAnime = media.kind == AniListKind.anime;
                return AniListPagedView<AniListCharacterItem>(
                  skeleton: AniListSkeleton.credit(paired: isAnime),
                  requestKey: (epoch, _language, _role),
                  initialItems: widget.initialCharacters,
                  columns: true,
                  header: Padding(
                    padding: EdgeInsets.fromLTRB(
                      aniListInset(box.maxWidth),
                      6,
                      16,
                      14,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (isAnime)
                          AniListLanguagePicker(
                            selected: _language,
                            onChanged: (v) => setState(() => _language = v),
                          ),
                        NouveauOptionPicker<String>(
                          title: context.tr('角色类型', 'Role'),
                          icon: Icons.theater_comedy_outlined,
                          options: {
                            '': context.tr('全部角色', 'All roles'),
                            'MAIN': context.tr('主角', 'Main'),
                            'SUPPORTING': context.tr('配角', 'Supporting'),
                            'BACKGROUND': context.tr('背景角色', 'Background'),
                          },
                          selected: _role,
                          onSelect: (v) => setState(() => _role = v),
                        ),
                      ],
                    ),
                  ),
                  load: (page) => controller.anilist.fetchCast(
                    mediaId: media.id,
                    page: page,
                    token: token,
                    role: _role.isEmpty ? null : _role,
                    language: _language.isEmpty ? null : _language,
                  ),
                  itemBuilder: (context, character) => AniListCreditCard(
                    controller: controller,
                    primary: character.character,
                    secondary: character.voiceActors,
                    emptyActor: isAnime && _language.isNotEmpty,
                  ),
                  emptyLabel: context.tr(
                    '暂无此类角色',
                    'No characters in this role',
                  ),
                );
              },
            ),
            AniListMediaTab.staff => AniListPagedView<AniListRef>(
              requestKey: epoch,
              initialItems: widget.initialStaff,
              columns: true,
              emptyLabel: context.tr('暂无制作人员记录', 'No staff credits available'),
              load: (page) => controller.anilist.fetchStaff(
                mediaId: media.id,
                page: page,
                token: token,
              ),
              itemBuilder: (context, ref) =>
                  AniListCreditCard(controller: controller, primary: ref),
            ),
            AniListMediaTab.reviews => _communitySection(reviews: true),
            AniListMediaTab.social => AniListFeed(
              controller: controller,
              mediaId: media.id,
            ),
            AniListMediaTab.stats => AniListResource<AniListDistributions>(
              loading: const AniListSkeletonList(
                item: AniListSkeleton.distribution(),
                count: 2,
              ),
              controller: controller,
              load: () => controller.anilist.fetchStats(
                media.id,
                token: controller.anilistToken,
              ),
              builder: (context, data, refresh) => LayoutBuilder(
                builder: (context, box) {
                  final inset = aniListInset(box.maxWidth);
                  return RefreshIndicator(
                    onRefresh: refresh,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(inset, 8, inset, 32),
                      children: [
                        if (data.statuses.isNotEmpty)
                          AniListDistribution(
                            title: media.kind == AniListKind.manga
                                ? context.tr('阅读状态', 'Reading status')
                                : context.tr('追番状态', 'Watch status'),
                            values: {
                              for (final entry in data.statuses.entries)
                                AniListMediaStatus.fromApi(entry.key)?.labelFor(
                                          media.kind,
                                          chinese: context.isChinese,
                                        ) ??
                                        entry.key:
                                    entry.value,
                            },
                          ),
                        if (data.scores.isNotEmpty) ...[
                          const SizedBox(height: 22),
                          AniListDistribution(
                            title: context.tr('评分分布', 'Score distribution'),
                            values: {
                              for (final key
                                  in data.scores.keys.toList()
                                    ..sort((a, b) => b.compareTo(a)))
                                (context.isChinese ? '$key 分' : '$key'):
                                    data.scores[key]!,
                            },
                          ),
                        ],
                        if (data.statuses.isEmpty && data.scores.isEmpty)
                          NouveauCrestEmptyState(
                            title: context.tr(
                              '暂无统计数据',
                              'No statistics available',
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            AniListMediaTab.recommendations => _communitySection(
              reviews: false,
            ),
          };
        },
      ),
    );
  }
}

/// Accessible labelled bars avoid tiny chart legends on small devices.
class AniListDistribution extends StatelessWidget {
  const AniListDistribution({
    super.key,
    required this.title,
    required this.values,
    this.onTap,
  });
  final String title;
  final Map<String, int> values;
  final ValueChanged<String>? onTap;
  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final text = Theme.of(context).textTheme;
    final max = values.values.fold(1, math.max);
    final total = values.values.fold(0, (a, b) => a + b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PrismSectionHeader(title: title, icon: Icons.bar_chart_rounded),
        const SizedBox(height: 12),
        AniListPanel(
          child: Column(
            children: [
              for (final entry in values.entries)
                PrismPress(
                  onTap: onTap == null ? null : () => onTap!(entry.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 7,
                      horizontal: 2,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            Text(
                              entry.key,
                              style: text.labelLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              alignment: WrapAlignment.end,
                              children: [
                                Text(
                                  '${entry.value}',
                                  style: text.labelMedium?.copyWith(
                                    color: palette.scheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (total > 0 && onTap == null)
                                  Text(
                                    '  ·  ${(entry.value * 100 / total).toStringAsFixed(1)}%',
                                    style: text.labelSmall,
                                  ),
                                if (onTap != null)
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    size: 16,
                                  ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        // The bar is relative to the peak, not progress towards
                        // a goal. Read the actual count and share above it.
                        ExcludeSemantics(
                          child: LinearProgressIndicator(
                            value: entry.value / max,
                            minHeight: 7,
                            borderRadius: BorderRadius.circular(9),
                            color: entry.value == max
                                ? palette.scheme.primary
                                : palette.scheme.primary.withValues(alpha: .58),
                            backgroundColor:
                                palette.scheme.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class AniListRecommendations extends StatefulWidget {
  const AniListRecommendations({
    super.key,
    required this.controller,
    this.bottom = 32,
    this.refresh = 0,
    this.userId,
  });
  final AppController controller;
  final double bottom;
  final int refresh;
  final int? userId;

  @override
  State<AniListRecommendations> createState() => _AniListRecommendationsState();
}

class _AniListRecommendationsState extends State<AniListRecommendations> {
  String _order = 'rating';

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller.aniListSession,
      builder: (context, _) {
        final epoch = controller.aniListSession.epoch;
        final canFilter =
            widget.userId == null && controller.isAniListAuthenticated;
        return AniListPagedView<AniListRecommendation>(
          skeleton: const AniListSkeleton.recommendation(paired: true),
          requestKey: (epoch, _order, widget.refresh, widget.userId),
          emptyLabel: context.tr('暂无推荐作品', 'No recommendations yet'),
          columns: true,
          bottom: widget.bottom,
          header: NouveauTabs<String>(
            options: {
              'rating': context.tr('高票推荐', 'Top rated'),
              'recent': context.tr('最近推荐', 'Recent'),
              'lowest': context.tr('低票优先', 'Lowest rated'),
              if (canFilter) 'mine': context.tr('基于我的列表', 'From my list'),
            },
            selected: !canFilter && _order == 'mine' ? 'rating' : _order,
            onSelect: (v) => setState(() => _order = v),
            padding: EdgeInsets.fromLTRB(
              aniListInset(MediaQuery.sizeOf(context).width),
              4,
              16,
              12,
            ),
          ),
          load: (page) => controller.anilist.fetchRecommendationFeed(
            page: page,
            token: controller.anilistToken,
            userId: widget.userId,
            recent: _order == 'recent',
            fromList: canFilter && _order == 'mine',
            lowest: _order == 'lowest',
          ),
          itemBuilder: (context, pair) => _RecommendationRow(
            key: ValueKey((epoch, pair.source.id, pair.target.id)),
            controller: controller,
            mediaId: pair.source.id,
            source: pair.source,
            item: pair.target,
            blocked: pair.blocked,
          ),
        );
      },
    );
  }
}

class _RecommendationRow extends StatefulWidget {
  const _RecommendationRow({
    super.key,
    required this.controller,
    required this.mediaId,
    required this.item,
    required this.blocked,
    this.source,
  });
  final AniListRef? source;
  final AppController controller;
  final int mediaId;
  final AniListRelatedItem item;
  final bool blocked;
  @override
  State<_RecommendationRow> createState() => _RecommendationRowState();
}

class _RecommendationRowState extends State<_RecommendationRow> {
  AniListRelatedItem get _item => widget.controller.aniListSession
      .recommendation(widget.mediaId, widget.item);
  bool _busy = false;

  Future<void> _vote(String rating) async {
    final controller = widget.controller;
    if (_busy ||
        !await requireAniListAccount(context, controller) ||
        !mounted) {
      return;
    }
    final epoch = controller.aniListSession.epoch;
    setState(() => _busy = true);
    try {
      final result = await controller.anilist.rateRecommendation(
        token: controller.anilistToken,
        mediaId: widget.mediaId,
        relatedId: _item.id,
        rating: _item.userRating == rating ? 'NO_RATING' : rating,
      );
      controller.aniListSession.recordRecommendation(
        widget.mediaId,
        result,
        epoch,
      );
    } catch (e) {
      if (mounted) showErrorToast(context, aniListError(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final score = _item.rating ?? 0;
    Widget button(String value, IconData icon, String label) => IconButton(
      tooltip: _item.userRating == value
          ? context.tr('取消投票', 'Remove vote')
          : label,
      onPressed: _busy ? null : () => _vote(value),
      color: _item.userRating == value
          ? scheme.primary
          : scheme.onSurfaceVariant,
      icon: Icon(icon, size: 20),
      isSelected: _item.userRating == value,
      selectedIcon: Icon(
        value == 'RATE_UP' ? Icons.thumb_up_rounded : Icons.thumb_down_rounded,
        size: 20,
      ),
    );
    final source = widget.source;
    return AniListPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (source != null) ...[
            PrismPress(
              onTap: () => openAniListRef(context, widget.controller, source),
              child: Row(
                children: [
                  AniListPortrait(source, width: 34, height: 46, radius: 7),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      (context.isChinese
                          ? '喜欢《${source.name}》的人也推荐'
                          : 'Fans of ${source.name} also recommend'),
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.primary,
                    size: 18,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              PrismPress(
                onTap: () =>
                    openAniListRef(context, widget.controller, _item.ref),
                child: AniListPortrait(_item.ref, width: 66, height: 96),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PrismPress(
                      onTap: () =>
                          openAniListRef(context, widget.controller, _item.ref),
                      child: Text(
                        _item.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        aniListLabel(_item.format, chinese: context.isChinese),
                        if (_item.averageScore != null)
                          '★ ${_item.averageScore}%',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!widget.blocked)
                          button(
                            'RATE_UP',
                            Icons.thumb_up_outlined,
                            context.tr('推荐', 'Recommend'),
                          ),
                        Text(
                          '${score > 0 ? '+' : ''}$score',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: scheme.primary),
                        ),
                        if (!widget.blocked)
                          button(
                            'RATE_DOWN',
                            Icons.thumb_down_outlined,
                            context.tr('不推荐', 'Not recommended'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
