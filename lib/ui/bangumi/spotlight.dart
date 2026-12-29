import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Maps public catalog data and local actions onto the poster carousel.
class BangumiSpotlight extends StatelessWidget {
  const BangumiSpotlight({
    super.key,
    required this.app,
    required this.items,
    required this.fromChart,
    this.seasonLabel,
  });
  final AppController app;
  final List<BangumiSubject> items;
  final bool fromChart;
  final String? seasonLabel;

  static final _trendingInfo = RegExp(
    r'^(?:([1-9]\d{0,3})话\s*/\s*)?((?:19|20)\d{2})年(?:\d{1,2}月(?:\d{1,2}日)?)?(?:\s*/|$)',
  );

  @override
  Widget build(BuildContext context) => NouveauPosterSpotlight(
    key: ValueKey((fromChart, app.bangumi.epoch)),
    slides: [for (final subject in items) _slide(context, subject)],
    label:
        seasonLabel ??
        (fromChart
            ? context.tr('人气精选', 'TRENDING')
            : context.tr('今日放送', 'TODAY')),
    icon: seasonLabel != null
        ? Icons.local_florist_rounded
        : fromChart
        ? Icons.local_fire_department_rounded
        : Icons.event_available_rounded,
    detailLabel: context.tr('查看详情', 'View details'),
    previousLabel: context.tr('上一个推荐', 'Previous pick'),
    nextLabel: context.tr('下一个推荐', 'Next pick'),
    posterUrlForWidth: bangumiCoverAt,
  );

  NouveauPosterSlide _slide(BuildContext context, BangumiSubject subject) {
    final title = bgmTitle(app, subject);
    final secondary = title == subject.name ? subject.nameCn : subject.name;
    final bookmark = bangumiBookmarkState(app, subject.slug);
    // The trending feed puts the episode count and date in a short info
    // line. Use these as display hints only, never as playback episode IDs.
    final brief = _trendingInfo.firstMatch(subject.summary);
    final year = subject.year > 0 ? '${subject.year}' : brief?[2];
    final episodes = subject.episodeCount > 0
        ? subject.episodeCount
        : int.tryParse(brief?[1] ?? '');
    final details = [
      if (subject.platform.isNotEmpty) subject.platform,
      ?year,
      if (episodes != null)
        context.tr('$episodes 集', '$episodes ${episodes == 1 ? 'ep' : 'eps'}'),
    ];
    return NouveauPosterSlide(
      id: subject.id,
      title: title,
      subtitle: secondary,
      posterUrl: subject.coverUrl,
      rating: subject.score > 0 ? subject.score.toStringAsFixed(1) : '',
      metadata: details,
      bookmarked: bookmark.marked,
      bookmarkLabel: bookmark.marked
          ? context.tr('移除 Shiori 书签', 'Remove Shiori bookmark')
          : context.tr('加入 Shiori 书签', 'Bookmark in Shiori'),
      onOpen: () => openBgmSubject(context, app, subject),
      onBookmark: () => toggleBangumiBookmark(
        app,
        subject,
        context: context,
        expected: bookmark,
      ),
    );
  }
}
