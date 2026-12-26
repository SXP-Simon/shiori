part of 'catalog.dart';

class _MediaRecommendations extends StatefulWidget {
  const _MediaRecommendations({
    super.key,
    required this.controller,
    required this.media,
    required this.blocked,
  });
  final AppController controller;
  final AniListRef media;
  final bool blocked;

  @override
  State<_MediaRecommendations> createState() => _MediaRecommendationsState();
}

class _MediaRecommendationsState extends State<_MediaRecommendations> {
  bool _saving = false;
  AppController get controller => widget.controller;

  Future<void> _choose() async {
    if (_saving ||
        widget.blocked ||
        !await requireAniListAccount(context, controller) ||
        !mounted) {
      return;
    }
    final epoch = controller.aniListSession.epoch;
    final media = widget.media;
    final choice = await Navigator.of(context).push<AniListRef>(
      MaterialPageRoute(
        builder: (picker) => AniListPageScaffold(
          title: (context.isChinese
              ? '为《${media.name}》添加推荐'
              : 'Recommend a title for ${media.name}'),
          child: AniListDiscover(
            controller: controller,
            initialKind: media.kind,
            onSelectMedia: (work) {
              if (work.id == media.id) {
                aniListToast(
                  picker,
                  context.tr('请选择另一部作品', 'Select a different title'),
                );
              } else if (work.details.recommendationBlocked) {
                aniListToast(
                  picker,
                  context.tr(
                    '这部作品暂不接受推荐',
                    'This title isn’t accepting recommendations.',
                  ),
                );
              } else {
                Navigator.pop(picker, work.ref);
              }
            },
          ),
        ),
      ),
    );
    if (!mounted ||
        choice == null ||
        controller.aniListSession.epoch != epoch) {
      return;
    }
    final confirm = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('添加社区推荐', 'Add a recommendation'),
      titleIcon: Icons.auto_awesome_outlined,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (context.isChinese
                  ? '将《${choice.name}》推荐给喜欢《${media.name}》的人。这条推荐会公开显示在 AniList，已有推荐将记为赞成票。'
                  : 'Recommend ${choice.name} to fans of ${media.name}? Your recommendation will be public on AniList. If it already exists, this adds an upvote.'),
            ),
            const SizedBox(height: 16),
            NouveauVineButton(
              icon: Icons.thumb_up_outlined,
              label: context.tr('确认公开推荐', 'Recommend publicly'),
              onPressed: () => Navigator.pop(sheet, true),
            ),
            const SizedBox(height: 8),
            NouveauVineButton(
              secondary: true,
              label: context.tr('取消', 'Cancel'),
              onPressed: () => Navigator.pop(sheet, false),
            ),
          ],
        ),
      ),
    );
    if (confirm != true ||
        !mounted ||
        epoch != controller.aniListSession.epoch) {
      return;
    }
    setState(() => _saving = true);
    try {
      final result = await controller.anilist.rateRecommendation(
        token: controller.anilistToken,
        mediaId: media.id,
        relatedId: choice.id,
        rating: 'RATE_UP',
      );
      if (epoch != controller.aniListSession.epoch) return;
      controller.aniListSession.recordRecommendation(
        media.id,
        result,
        epoch,
        submitted: true,
      );
      if (!mounted) return;
      aniListToast(
        context,
        (context.isChinese
            ? '已推荐《${choice.name}》'
            : 'Recommended ${choice.name}'),
      );
    } catch (e) {
      if (mounted) aniListToast(context, aniListError(context, e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final epoch = controller.aniListSession.epoch;
    final media = widget.media;
    final added = controller.aniListSession.submissions(media.id);
    final ids = added.map((item) => item.id).toSet();
    return AniListPagedView<AniListRelatedItem>(
      skeleton: const AniListSkeleton.recommendation(),
      requestKey: (epoch, media.id, added.length),
      emptyLabel: context.tr('暂无推荐作品', 'No recommendations yet'),
      columns: true,
      header: widget.blocked
          ? null
          : Padding(
              padding: EdgeInsets.fromLTRB(
                aniListInset(MediaQuery.sizeOf(context).width),
                4,
                16,
                14,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: NouveauTheaterRoutePill(
                  label: _saving
                      ? context.tr('正在提交…', 'Sending…')
                      : context.tr('添加推荐', 'Recommend'),
                  icon: Icons.add_rounded,
                  onTap: _saving ? null : _choose,
                ),
              ),
            ),
      load: (page) async {
        final result = await controller.anilist.fetchRecommendations(
          mediaId: media.id,
          page: page,
          token: controller.anilistToken,
        );
        return AniListPage([
          if (page == 1) ...added,
          ...result.items.where((item) => !ids.contains(item.id)),
        ], hasNext: result.hasNext);
      },
      itemBuilder: (context, item) => _RecommendationRow(
        key: ValueKey((epoch, item.id)),
        controller: controller,
        mediaId: media.id,
        item: item,
        blocked: widget.blocked,
      ),
    );
  }
}
